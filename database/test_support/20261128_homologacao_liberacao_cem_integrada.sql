-- Exclusivamente ewgest-restauracao-teste. Funções de produção revisadas; não executar na produção.
CREATE OR REPLACE FUNCTION public.ew_registrar_liberacao_componente(p_esquadria_id uuid, p_quantidade integer, p_data_liberacao date, p_fabrica text, p_componente text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid();v_e public.esquadrias%rowtype;
 v_tipo text:=lower(btrim(coalesce(p_componente,'')));
 v_fabrica text:=upper(btrim(coalesce(p_fabrica,'')));
 v_c integer;v_m integer;v_f integer;v_frame integer;v_folhas integer;
 v_id uuid;
begin
 PERFORM public.ew_exigir_permissao('liberacoes.criar');
 perform public.ew_exigir_sessao_atual();
 if v_uid is null then raise exception 'Entre no sistema para registrar uma liberação.';end if;
 if p_quantidade is null or p_quantidade<1 or p_quantidade>100000
 then raise exception 'Informe quantidade inteira e positiva.';end if;
 if p_data_liberacao is null or p_data_liberacao>current_date or p_data_liberacao<date '2000-01-01'
 then raise exception 'Data de liberação inválida.';end if;
 if v_tipo<>'completo'
 then raise exception 'A liberação deve ser da esquadria completa.';end if;
 if v_fabrica<>'' and v_fabrica not in ('AFOGADOS','IMBIRIBEIRA')
 then raise exception 'Fábrica inválida.';end if;
 select * into v_e from public.esquadrias where id=p_esquadria_id for update;
 if not found then raise exception 'Esquadria não encontrada.';end if;
 if not exists(select 1 from public.usuarios_empresas ue where ue.usuario_id=v_uid
   and ue.empresa_id=v_e.empresa_id and public.ew_pode(v_e.empresa_id,'liberacoes.criar'))
 then raise exception 'Usuário não autorizado para liberar esta esquadria.';end if;
 if v_tipo<>'completo' and
    (v_e.descricao !~* '[0-9]{1,2}[[:space:]-]*FOLHA' or
     v_e.descricao ~* 'MAXIM[[:space:]-]*AR')
 then raise exception 'Esta esquadria deve ser liberada como conjunto completo.';end if;
 select coalesce(sum(quantidade) filter(where tipo_componente='completo'),0)::integer,
        coalesce(sum(quantidade) filter(where tipo_componente='marco'),0)::integer,
        coalesce(sum(quantidade) filter(where tipo_componente='folhas'),0)::integer
   into v_c,v_m,v_f from public.liberacoes_corte
  where esquadria_id=p_esquadria_id and cancelado_em is null;
 v_frame:=v_c+v_m+(case when v_tipo in ('completo','marco') then p_quantidade else 0 end);
 v_folhas:=v_c+v_f+(case when v_tipo in ('completo','folhas') then p_quantidade else 0 end);
 if v_frame>v_e.quantidade or v_folhas>v_e.quantidade then
   raise exception 'Quantidade excede o saldo desta parte. Marcos disponíveis: %, conjuntos de folhas disponíveis: %.',
   v_e.quantidade-v_c-v_m,v_e.quantidade-v_c-v_f;
 end if;
 insert into public.liberacoes_corte
  (esquadria_id,quantidade,data_liberacao,usuario_id,fabrica,tipo_componente)
 values(p_esquadria_id,p_quantidade,p_data_liberacao,v_uid,
        nullif(v_fabrica,''),v_tipo)
 returning id into v_id;
 -- qtd_liberada permanece inteira: conta unidades com pelo menos uma parte liberada.
 -- Para a AREA liberada usa-se 100% completo, 50% marco e 50% folhas.
 update public.esquadrias set qtd_liberada=greatest(v_frame,v_folhas)
 where id=p_esquadria_id;
 return jsonb_build_object('registro_id',v_id,'quantidade_liberada',p_quantidade,
  'tipo_componente',v_tipo,'fabrica',nullif(v_fabrica,''),
  'marcos_liberados',v_frame,'conjuntos_folhas_liberados',v_folhas,
  'saldo_marcos',v_e.quantidade-v_frame,'saldo_folhas',v_e.quantidade-v_folhas);
end;
$function$;
REVOKE ALL ON FUNCTION public.ew_registrar_liberacao_componente(uuid, integer, date, text, text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.ew_registrar_liberacao_componente(uuid, integer, date, text, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.registrar_liberacao_corte_fabrica(p_esquadria_id uuid, p_quantidade integer, p_data_liberacao date, p_fabrica text)
 RETURNS jsonb
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select public.ew_registrar_liberacao_componente(
 p_esquadria_id,p_quantidade,p_data_liberacao,p_fabrica,'completo');
$function$;
REVOKE ALL ON FUNCTION public.registrar_liberacao_corte_fabrica(uuid, integer, date, text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.registrar_liberacao_corte_fabrica(uuid, integer, date, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.ew_liberar_plano_corte_componente(p_esquadria_id uuid, p_quantidade integer, p_data_liberacao date, p_fabrica text, p_materiais jsonb, p_fonte text, p_arquivo_nome text, p_operacao_id uuid, p_componente text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_usuario uuid:=auth.uid();v_item public.esquadrias%ROWTYPE;v_op uuid;
 v_result jsonb;v_liberacao uuid;v_entrada jsonb;v_variacao uuid;v_tipo text;
 v_length integer;v_unidade text;v_quantidade numeric;v_saldo numeric;v_local text;
 v_materiais_count integer;v_seen text[]:=ARRAY[]::text[];v_key text;
BEGIN
 PERFORM public.ew_exigir_permissao('liberacoes.criar');
  PERFORM public.ew_exigir_sessao_atual();
 IF v_usuario IS NULL OR p_operacao_id IS NULL THEN RAISE EXCEPTION 'Sessão ou operação inválida.';END IF;
 SELECT id INTO v_op FROM public.ew_planos_liberados WHERE operacao_id=p_operacao_id;
 IF FOUND THEN RETURN jsonb_build_object('plano_id',v_op,'repetida',true);END IF;
 SELECT * INTO v_item FROM public.esquadrias WHERE id=p_esquadria_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Esquadria não encontrada.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue WHERE ue.usuario_id=v_usuario
     AND ue.empresa_id=v_item.empresa_id AND public.ew_pode(v_item.empresa_id,'liberacoes.criar'))
 THEN RAISE EXCEPTION 'Usuário não autorizado para esta liberação.';END IF;
 IF jsonb_typeof(p_materiais) IS DISTINCT FROM 'array' THEN
   RAISE EXCEPTION 'Lista de materiais inválida.';END IF;
 v_materiais_count:=jsonb_array_length(p_materiais);
 IF v_materiais_count>150 THEN RAISE EXCEPTION 'Limite de 150 linhas de materiais por liberação.'; END IF;
 IF p_fonte NOT IN ('MANUAL','CEM_CONFERIDO','SEM_BAIXA') THEN RAISE EXCEPTION 'Origem inválida.';END IF;
 IF v_materiais_count=0 AND p_fonte<>'SEM_BAIXA' THEN RAISE EXCEPTION 'Confirme sem baixa ou informe os materiais.';END IF;
 IF v_materiais_count>0 AND p_fonte='SEM_BAIXA' THEN RAISE EXCEPTION 'Informe a origem dos materiais.';END IF;
 IF v_materiais_count>0 AND NOT EXISTS(SELECT 1 FROM public.ew_estoques_locais l
   WHERE l.empresa_id=v_item.empresa_id AND l.obra_id=v_item.obra_id AND l.excluido_em IS NULL)
 THEN RAISE EXCEPTION 'Estoque da obra não existe ou está arquivado. Nenhuma baixa foi feita.'; END IF;
 IF length(coalesce(p_arquivo_nome,''))>240 THEN RAISE EXCEPTION 'Nome de arquivo inválido.';END IF;
 -- Valida todos os materiais antes de criar a liberação.
 FOR v_entrada IN SELECT value FROM jsonb_array_elements(p_materiais) LOOP
   IF jsonb_typeof(v_entrada)<>'object' THEN RAISE EXCEPTION 'Linha de material inválida.';END IF;
   v_variacao:=(v_entrada->>'variacao_id')::uuid;
   v_length:=nullif(v_entrada->>'comprimento_mm','')::integer;
   v_unidade:=v_entrada->>'unidade';
   v_local:=upper(btrim(coalesce(nullif(v_entrada->>'local_estoque',''),'IMBIRIBEIRA')));
   if not exists(select 1 from public.ew_locais_fisicos l where l.empresa_id=v_item.empresa_id and l.nome=v_local and l.ativo) then raise exception 'Local físico inválido para material.';end if;
   v_quantidade:=(v_entrada->>'quantidade')::numeric;
   SELECT tipo INTO v_tipo FROM public.ew_materiais_variacoes
     WHERE id=v_variacao AND empresa_id=v_item.empresa_id AND ativo=true;
   IF v_tipo IS NULL THEN RAISE EXCEPTION 'Material não encontrado nesta empresa.';END IF;
   IF v_quantidade IS NULL OR v_quantidade<=0 OR v_quantidade>1000000
     OR (v_tipo='perfil' AND (v_unidade<>'BARRA' OR v_length NOT BETWEEN 100 AND 20000
         OR v_quantidade<>trunc(v_quantidade)))
     OR (v_tipo='acessorio' AND (v_length IS NOT NULL OR v_unidade NOT IN ('PC','PR','CJ','MT','KG','UN')))
   THEN RAISE EXCEPTION 'Quantidade, unidade ou comprimento de material inválido.';END IF;
   v_key:=v_variacao::text||'|'||coalesce(v_length::text,'-')||'|'||v_unidade||'|'||v_local;
   IF v_key=ANY(v_seen) THEN RAISE EXCEPTION 'O mesmo material/comprimento foi repetido no espelho.';END IF;
   v_seen:=array_append(v_seen,v_key);
 END LOOP;
 -- O próprio registro original respeita saldo pendente e fábrica.
 v_result:=public.ew_registrar_liberacao_componente(p_esquadria_id,p_quantidade,p_data_liberacao,p_fabrica,p_componente);
 v_liberacao:=(v_result->>'registro_id')::uuid;
 INSERT INTO public.ew_planos_liberados
 (operacao_id,empresa_id,obra_id,esquadria_id,liberacao_id,fonte,arquivo_nome,
  materiais_confirmados,data_liberacao,usuario_id)
 VALUES(p_operacao_id,v_item.empresa_id,v_item.obra_id,v_item.id,v_liberacao,p_fonte,
  nullif(btrim(coalesce(p_arquivo_nome,'')),''),p_materiais,p_data_liberacao,v_usuario)
 RETURNING id INTO v_op;
 -- A liberação registra o plano impresso. Só o almoxarife entrega/baixa depois.
 RETURN v_result||jsonb_build_object('plano_id',v_op,'tipo_componente',p_componente,'linhas_baixadas',0,'linhas_pendentes_entrega',v_materiais_count,'repetida',false);
END;$function$;
REVOKE ALL ON FUNCTION public.ew_liberar_plano_corte_componente(uuid, integer, date, text, jsonb, text, text, uuid, text) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.ew_liberar_plano_corte_componente(uuid, integer, date, text, jsonb, text, text, uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.ew_liberar_plano_corte_revisado(p_esquadria_id uuid, p_quantidade integer, p_data_liberacao date, p_fabrica text, p_materiais jsonb, p_fonte text, p_arquivo_nome text, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_usuario uuid:=auth.uid();v_item public.esquadrias%ROWTYPE;v_op uuid;
 v_result jsonb;v_liberacao uuid;v_entrada jsonb;v_variacao uuid;v_tipo text;
 v_length integer;v_unidade text;v_quantidade numeric;v_saldo numeric;v_local text;
 v_materiais_count integer;v_seen text[]:=ARRAY[]::text[];v_key text;
BEGIN
 PERFORM public.ew_exigir_permissao('liberacoes.criar');
  PERFORM public.ew_exigir_sessao_atual();
 IF v_usuario IS NULL OR p_operacao_id IS NULL THEN RAISE EXCEPTION 'Sessão ou operação inválida.';END IF;
 SELECT id INTO v_op FROM public.ew_planos_liberados WHERE operacao_id=p_operacao_id;
 IF FOUND THEN RETURN jsonb_build_object('plano_id',v_op,'repetida',true);END IF;
 SELECT * INTO v_item FROM public.esquadrias WHERE id=p_esquadria_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Esquadria não encontrada.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.usuarios_empresas ue WHERE ue.usuario_id=v_usuario
     AND ue.empresa_id=v_item.empresa_id AND public.ew_pode(v_item.empresa_id,'liberacoes.criar'))
 THEN RAISE EXCEPTION 'Usuário não autorizado para esta liberação.';END IF;
 IF jsonb_typeof(p_materiais) IS DISTINCT FROM 'array' THEN
   RAISE EXCEPTION 'Lista de materiais inválida.';END IF;
 v_materiais_count:=jsonb_array_length(p_materiais);
 IF v_materiais_count>150 THEN RAISE EXCEPTION 'Limite de 150 linhas de materiais por liberação.'; END IF;
 IF p_fonte NOT IN ('MANUAL','CEM_CONFERIDO','SEM_BAIXA') THEN RAISE EXCEPTION 'Origem inválida.';END IF;
 IF v_materiais_count=0 AND p_fonte<>'SEM_BAIXA' THEN RAISE EXCEPTION 'Confirme sem baixa ou informe os materiais.';END IF;
 IF v_materiais_count>0 AND p_fonte='SEM_BAIXA' THEN RAISE EXCEPTION 'Informe a origem dos materiais.';END IF;
 IF v_materiais_count>0 AND NOT EXISTS(SELECT 1 FROM public.ew_estoques_locais l
   WHERE l.empresa_id=v_item.empresa_id AND l.obra_id=v_item.obra_id AND l.excluido_em IS NULL)
 THEN RAISE EXCEPTION 'Estoque da obra não existe ou está arquivado. Nenhuma baixa foi feita.'; END IF;
 IF length(coalesce(p_arquivo_nome,''))>240 THEN RAISE EXCEPTION 'Nome de arquivo inválido.';END IF;
 -- Valida todos os materiais antes de criar a liberação.
 FOR v_entrada IN SELECT value FROM jsonb_array_elements(p_materiais) LOOP
   IF jsonb_typeof(v_entrada)<>'object' THEN RAISE EXCEPTION 'Linha de material inválida.';END IF;
   v_variacao:=(v_entrada->>'variacao_id')::uuid;
   v_length:=nullif(v_entrada->>'comprimento_mm','')::integer;
   v_unidade:=v_entrada->>'unidade';
   v_local:=upper(btrim(coalesce(nullif(v_entrada->>'local_estoque',''),'IMBIRIBEIRA')));
   if not exists(select 1 from public.ew_locais_fisicos l where l.empresa_id=v_item.empresa_id and l.nome=v_local and l.ativo) then raise exception 'Local físico inválido para material.';end if;
   v_quantidade:=(v_entrada->>'quantidade')::numeric;
   SELECT tipo INTO v_tipo FROM public.ew_materiais_variacoes
     WHERE id=v_variacao AND empresa_id=v_item.empresa_id AND ativo=true;
   IF v_tipo IS NULL THEN RAISE EXCEPTION 'Material não encontrado nesta empresa.';END IF;
   IF v_quantidade IS NULL OR v_quantidade<=0 OR v_quantidade>1000000
     OR (v_tipo='perfil' AND (v_unidade<>'BARRA' OR v_length NOT BETWEEN 100 AND 20000
         OR v_quantidade<>trunc(v_quantidade)))
     OR (v_tipo='acessorio' AND (v_length IS NOT NULL OR v_unidade NOT IN ('PC','PR','CJ','MT','KG','UN')))
   THEN RAISE EXCEPTION 'Quantidade, unidade ou comprimento de material inválido.';END IF;
   v_key:=v_variacao::text||'|'||coalesce(v_length::text,'-')||'|'||v_unidade||'|'||v_local;
   IF v_key=ANY(v_seen) THEN RAISE EXCEPTION 'O mesmo material/comprimento foi repetido no espelho.';END IF;
   v_seen:=array_append(v_seen,v_key);
 END LOOP;
 -- O próprio registro original respeita saldo pendente e fábrica.
 v_result:=public.registrar_liberacao_corte_fabrica(p_esquadria_id,p_quantidade,p_data_liberacao,p_fabrica);
 v_liberacao:=(v_result->>'registro_id')::uuid;
 INSERT INTO public.ew_planos_liberados
 (operacao_id,empresa_id,obra_id,esquadria_id,liberacao_id,fonte,arquivo_nome,
  materiais_confirmados,data_liberacao,usuario_id)
 VALUES(p_operacao_id,v_item.empresa_id,v_item.obra_id,v_item.id,v_liberacao,p_fonte,
  nullif(btrim(coalesce(p_arquivo_nome,'')),''),p_materiais,p_data_liberacao,v_usuario)
 RETURNING id INTO v_op;
 -- A liberação registra o plano impresso. Só o almoxarife entrega/baixa depois.
 RETURN v_result||jsonb_build_object('plano_id',v_op,'linhas_baixadas',0,'linhas_pendentes_entrega',v_materiais_count,'repetida',false);
END;$function$;
REVOKE ALL ON FUNCTION public.ew_liberar_plano_corte_revisado(uuid, integer, date, text, jsonb, text, text, uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.ew_liberar_plano_corte_revisado(uuid, integer, date, text, jsonb, text, text, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.ew_liberar_lote_cem(p_obra_id uuid, p_data_liberacao date, p_fabrica text, p_itens jsonb, p_materiais jsonb, p_arquivo_nome text, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_uid uuid:=auth.uid();v_empresa uuid;v_lote uuid;v_item jsonb;v_esq public.esquadrias%rowtype;
 v_variacao uuid;v_tipo text;v_length integer;v_unit text;v_qty numeric;v_local text;
 v_key text;v_keys text[]:=array[]::text[];v_seen uuid[]:=array[]::uuid[];v_saldo numeric;
 v_reply jsonb;v_release_id uuid;v_items int:=0;v_total int:=0;v_mat_count int;
BEGIN
 PERFORM public.ew_exigir_permissao('liberacoes.criar');
  PERFORM public.ew_exigir_sessao_atual();
 if v_uid is null or p_operacao_id is null then raise exception 'Sessão ou operação inválida.';end if;
 select id into v_lote from public.ew_liberacoes_lotes where operacao_id=p_operacao_id;
 if found then return jsonb_build_object('repetida',true,'lote_id',v_lote);end if;
 select empresa_id into v_empresa from public.obras where id=p_obra_id;
 if v_empresa is null then raise exception 'Obra não encontrada.';end if;
 if not exists(select 1 from public.usuarios_empresas u where u.usuario_id=v_uid
  and u.empresa_id=v_empresa and public.ew_pode(v_empresa,'liberacoes.criar'))
 then raise exception 'Usuário sem permissão para liberar corte.';end if;
 if p_data_liberacao is null or p_data_liberacao<date '2000-01-01'
  or p_data_liberacao>current_date or p_fabrica not in ('IMBIRIBEIRA','AFOGADOS')
 then raise exception 'Data ou fábrica de produção inválida.';end if;
 if char_length(btrim(coalesce(p_arquivo_nome,''))) not between 1 and 240
  then raise exception 'Informe um arquivo CEM válido.';end if;
 if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) not between 1 and 150
 then raise exception 'Selecione de 1 a 150 esquadrias.';end if;
 if jsonb_typeof(p_materiais) is distinct from 'array'
 then raise exception 'Espelho de materiais inválido.';end if;
 v_mat_count:=jsonb_array_length(p_materiais);
 if v_mat_count>250 then raise exception 'Espelho excedeu 250 materiais.';end if;
 if v_mat_count>0 and not exists(select 1 from public.ew_estoques_locais
   where obra_id=p_obra_id and empresa_id=v_empresa and excluido_em is null)
 then raise exception 'Estoque da obra não existe ou está arquivado.';end if;
 -- Bloqueia apenas as esquadrias escolhidas, na mesma ordem em tentativas concorrentes.
 for v_item in select value from jsonb_array_elements(p_itens) order by value->>'esquadria_id' loop
   if jsonb_typeof(v_item)<>'object' then raise exception 'Linha de esquadria inválida.';end if;
   select * into v_esq from public.esquadrias
     where id=(v_item->>'esquadria_id')::uuid and obra_id=p_obra_id and empresa_id=v_empresa for update;
   if not found then raise exception 'Esquadria do espelho não pertence à obra.';end if;
   if v_esq.id=any(v_seen) then raise exception 'Esquadria duplicada no espelho.';end if;
   v_seen:=array_append(v_seen,v_esq.id);
   if nullif(v_item->>'quantidade','')::integer is null
     or (v_item->>'quantidade')::numeric<>trunc((v_item->>'quantidade')::numeric)
     or (v_item->>'quantidade')::integer<1
     or (v_item->>'quantidade')::integer>v_esq.quantidade-v_esq.qtd_liberada
   then raise exception 'Quantidade supera as unidades aguardando liberação da esquadria %.',v_esq.codigo;end if;
 end loop;
 -- Confere todos os materiais antes de lançar QUALQUER saída de estoque.
 for v_item in select value from jsonb_array_elements(p_materiais) loop
   if jsonb_typeof(v_item)<>'object' then raise exception 'Linha de material inválida.';end if;
   v_variacao:=(v_item->>'variacao_id')::uuid;
   v_length:=nullif(v_item->>'comprimento_mm','')::integer;
   v_unit:=v_item->>'unidade';
   v_qty:=(v_item->>'quantidade')::numeric;
   v_local:=upper(btrim(coalesce(v_item->>'local_estoque','')));
   select tipo into v_tipo from public.ew_materiais_variacoes where id=v_variacao and
     empresa_id=v_empresa and ativo;
   if v_tipo is null then raise exception 'Material não encontrado no catálogo da empresa.';end if;
   if not exists(select 1 from public.ew_locais_fisicos l where l.empresa_id=v_empresa and l.nome=v_local and l.ativo)
   then raise exception 'Escolha o galpão do material.';end if;
   if v_qty is null or v_qty<=0 or v_qty>1000000 or
      (v_tipo='perfil' and (v_unit<>'BARRA' or v_length not between 100 and 20000 or v_qty<>trunc(v_qty))) or
      (v_tipo='acessorio' and (v_length is not null or v_unit not in ('PC','PR','CJ','MT','KG','UN')))
   then raise exception 'Quantidade, unidade ou comprimento inválidos no espelho.';end if;
   v_key:=v_variacao::text||'|'||coalesce(v_length::text,'-')||'|'||v_unit||'|'||v_local;
   if v_key=any(v_keys) then raise exception 'Material repetido no mesmo galpão: agrupe a quantidade.';end if;
   v_keys:=array_append(v_keys,v_key);
 end loop;
 -- Registra lote antes das demais operações, idempotência por UUID único.
 insert into public.ew_liberacoes_lotes
 (operacao_id,empresa_id,obra_id,data_liberacao,fabrica,arquivo_nome,itens_confirmados,materiais_confirmados,criado_por)
 values(p_operacao_id,v_empresa,p_obra_id,p_data_liberacao,p_fabrica,p_arquivo_nome,p_itens,p_materiais,v_uid)
 returning id into v_lote;
 for v_item in select value from jsonb_array_elements(p_itens) order by value->>'esquadria_id' loop
   v_reply:=public.registrar_liberacao_corte_fabrica(
      (v_item->>'esquadria_id')::uuid,(v_item->>'quantidade')::integer,p_data_liberacao,p_fabrica);
   v_release_id:=(v_reply->>'registro_id')::uuid;
   insert into public.ew_planos_liberados
   (operacao_id,empresa_id,obra_id,esquadria_id,liberacao_id,fonte,arquivo_nome,
     materiais_confirmados,data_liberacao,usuario_id)
   values(gen_random_uuid(),v_empresa,p_obra_id,(v_item->>'esquadria_id')::uuid,v_release_id,
     'CEM_CONFERIDO',p_arquivo_nome,'[]'::jsonb,p_data_liberacao,v_uid);
   v_items:=v_items+1;
   v_total:=v_total+(v_item->>'quantidade')::integer;
 end loop;
 -- Materiais ficam pendentes para entrega física, sem debitar estoque na liberação.
 return jsonb_build_object('repetida',false,'lote_id',v_lote,'itens_liberados',v_items,
   'unidades_liberadas',v_total,'linhas_baixadas',0,'linhas_pendentes_entrega',v_mat_count);
end;$function$;
REVOKE ALL ON FUNCTION public.ew_liberar_lote_cem(uuid, date, text, jsonb, jsonb, text, uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.ew_liberar_lote_cem(uuid, date, text, jsonb, jsonb, text, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.ew_confirmar_entrega_producao(p_empresa_id uuid, p_obra_id uuid, p_tipo text, p_referencia_id uuid, p_operacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 v_uid uuid:=auth.uid();
 v_plano public.ew_planos_liberados%rowtype;v_lote public.ew_liberacoes_lotes%rowtype;
 v_materiais jsonb;v_item jsonb;
 v_var uuid;v_length integer;v_unit text;v_qty numeric;v_local text;
 v_stock numeric;v_tp text;v_n integer:=0;v_liberacao uuid;v_lote_id uuid;
begin
 IF NOT public.ew_pode(p_empresa_id,'estoque.baixar') OR NOT public.ew_pode(p_empresa_id,'estoque.consultar') THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: entrega à produção exige baixa e consulta de estoque.'; END IF;
 perform public.ew_exigir_sessao_atual();
 if v_uid is null or p_empresa_id is null or p_obra_id is null or p_referencia_id is null
  or p_operacao_id is null or p_tipo not in ('PLANO','LOTE')
  or not exists(select 1 from public.usuarios_empresas u where u.usuario_id=v_uid
   and u.empresa_id=p_empresa_id and public.ew_pode(p_empresa_id,'estoque.baixar'))
 then raise exception 'Sem permissão para baixar materiais da produção.';end if;
 if not exists(select 1 from public.obras o where o.id=p_obra_id and o.empresa_id=p_empresa_id
   and o.arquivada_em is null)
 then raise exception 'Obra não encontrada ou arquivada.';end if;
 if not exists(select 1 from public.ew_estoques_locais l where l.empresa_id=p_empresa_id
   and l.obra_id=p_obra_id and l.excluido_em is null)
 then raise exception 'Estoque desta obra não está ativo.';end if;
 -- Bloqueio estável entre tentativas simultâneas de entrega do mesmo relatório.
 perform pg_catalog.pg_advisory_xact_lock(
  pg_catalog.hashtextextended(p_tipo||'|'||p_referencia_id::text,773428));
 if p_tipo='PLANO' then
  select * into v_plano from public.ew_planos_liberados p
   where p.empresa_id=p_empresa_id and p.obra_id=p_obra_id
    and p.id=p_referencia_id for update;
  if not found or not exists(select 1 from public.liberacoes_corte l
    where l.id=v_plano.liberacao_id and l.cancelado_em is null)
  then raise exception 'Liberação não encontrada ou cancelada.';end if;
  if v_plano.entregue_em is not null then
   if v_plano.entrega_operacao_id=p_operacao_id then
    return jsonb_build_object('repetida',true,'referencia_id',p_referencia_id);end if;
   raise exception 'Este relatório já teve baixa física. Não duplique a entrega.';end if;
  if exists(select 1 from public.ew_estoque_obras_movimentos m
    where m.empresa_id=p_empresa_id and m.obra_id=p_obra_id
     and m.liberacao_id=v_plano.liberacao_id and m.origem='PLANO_CORTE')
   then raise exception 'Liberação antiga já movimentou estoque. Não executar nova baixa.';end if;
  v_materiais:=v_plano.materiais_confirmados;
  v_liberacao:=v_plano.liberacao_id;
 else
  select * into v_lote from public.ew_liberacoes_lotes l
   where l.empresa_id=p_empresa_id and l.obra_id=p_obra_id
    and l.id=p_referencia_id for update;
  if not found or v_lote.cancelado_em is not null
   then raise exception 'Lote de liberação não encontrado ou cancelado.';end if;
  if v_lote.entregue_em is not null then
   if v_lote.entrega_operacao_id=p_operacao_id then
    return jsonb_build_object('repetida',true,'referencia_id',p_referencia_id);end if;
   raise exception 'Este lote já teve baixa física. Não repita a entrega.';end if;
  if exists(select 1 from public.ew_estoque_obras_movimentos m
    where m.empresa_id=p_empresa_id and m.obra_id=p_obra_id
     and m.lote_id=v_lote.id and m.origem='PLANO_CORTE_LOTE')
   then raise exception 'Lote antigo já movimentou estoque. Não executar nova baixa.';end if;
  v_materiais:=v_lote.materiais_confirmados;v_lote_id:=v_lote.id;
 end if;
 if jsonb_typeof(v_materiais) is distinct from 'array'
   or jsonb_array_length(v_materiais) not between 1 and 250
 then raise exception 'Relatório não possui materiais pendentes de entrega.';end if;
 -- Locks no MESMO escopo das rotinas atuais, sempre em ordem, evitando concorrência
 -- com transferências, estorno de NF e baixas de outras liberações.
 for v_item in select value from jsonb_array_elements(v_materiais)
  order by value->>'variacao_id',value->>'comprimento_mm',value->>'unidade' loop
   if jsonb_typeof(v_item)<>'object' then raise exception 'Linha inválida do relatório.';end if;
   v_var:=(v_item->>'variacao_id')::uuid;
   v_length:=nullif(v_item->>'comprimento_mm','')::integer;
   v_unit:=v_item->>'unidade';
   v_local:=upper(btrim(coalesce(v_item->>'local_estoque','')));
   v_qty:=(v_item->>'quantidade')::numeric;
   select tipo into v_tp from public.ew_materiais_variacoes v
    where v.id=v_var and v.empresa_id=p_empresa_id;
   if v_tp is null or v_qty is null or v_qty<=0 or v_qty>1000000
      or (v_tp='perfil' and (v_unit<>'BARRA' or v_length not between 100 and 20000
          or v_qty<>trunc(v_qty)))
      or (v_tp='acessorio' and (v_length is not null
          or v_unit not in ('PC','PR','CJ','MT','KG','UN')
          or v_qty<>round(v_qty,3)))
   then raise exception 'Material ou quantidade inválidos no relatório de liberação.';end if;
   if not exists(select 1 from public.ew_locais_fisicos f
     where f.empresa_id=p_empresa_id and f.nome=v_local and f.ativo)
   then raise exception 'Galpão original do relatório está inativo. Concilie antes da entrega.';end if;
   perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    p_obra_id::text||'|'||v_var::text||'|'||coalesce(v_length::text,'-')||'|'||v_unit,34777));
   select coalesce(sum(m.quantidade_delta),0) into v_stock
    from public.ew_estoque_obras_movimentos m
    where m.empresa_id=p_empresa_id and m.obra_id=p_obra_id
     and m.variacao_id=v_var and m.comprimento_mm is not distinct from v_length
     and m.unidade=v_unit and m.local_estoque=v_local;
   if v_stock<v_qty then raise exception
    'Entrega bloqueada: saldo insuficiente de % no galpão %. Disponível % %, necessário % %.',
    v_var,v_local,v_stock,v_unit,v_qty,v_unit;end if;
 end loop;
 -- Todos os saldos foram validados. A transação inteira reverte se qualquer
 -- linha de movimentação falhar; nunca entrega pela metade.
 for v_item in select value from jsonb_array_elements(v_materiais) loop
   v_var:=(v_item->>'variacao_id')::uuid;
   v_length:=nullif(v_item->>'comprimento_mm','')::integer;
   v_unit:=v_item->>'unidade';v_local:=upper(btrim(v_item->>'local_estoque'));
   v_qty:=(v_item->>'quantidade')::numeric;
   insert into public.ew_estoque_obras_movimentos
    (empresa_id,obra_id,variacao_id,comprimento_mm,unidade,quantidade_delta,
     origem,liberacao_id,lote_id,operacao_id,observacao,usuario_id,local_estoque)
   values(p_empresa_id,p_obra_id,v_var,v_length,v_unit,-v_qty,
    case when p_tipo='PLANO' then 'PLANO_CORTE' else 'PLANO_CORTE_LOTE' end,
    v_liberacao,v_lote_id,gen_random_uuid(),
    'Material entregue pelo almoxarife à produção — liberação '||p_referencia_id::text,
    v_uid,v_local);
   v_n:=v_n+1;
 end loop;
 if p_tipo='PLANO' then
   update public.ew_planos_liberados
   set entregue_em=now(),entregue_por=v_uid,entrega_operacao_id=p_operacao_id
   where id=p_referencia_id and empresa_id=p_empresa_id;
 else
   update public.ew_liberacoes_lotes
   set entregue_em=now(),entregue_por=v_uid,entrega_operacao_id=p_operacao_id
   where id=p_referencia_id and empresa_id=p_empresa_id;
 end if;
 return jsonb_build_object('repetida',false,'linhas_baixadas',v_n,
  'obra_id',p_obra_id,'tipo',p_tipo,'referencia_id',p_referencia_id);
end
$function$;
REVOKE ALL ON FUNCTION public.ew_confirmar_entrega_producao(uuid, uuid, text, uuid, uuid) FROM PUBLIC, anon, service_role;
GRANT EXECUTE ON FUNCTION public.ew_confirmar_entrega_producao(uuid, uuid, text, uuid, uuid) TO authenticated;
