-- PROPOSTA: três proteções ausentes, somente para estoque e faturamento.
-- Depende de PR #190, constraints empresariais e autorização de aplicação em homologação.
-- Não inclui operações de numeração ou migração do PR #186.
CREATE OR REPLACE FUNCTION ew_compras_interna.proteger_obra_financeiro_romaneio()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 -- Permitir regularização por cancelamento de documentos legados, sem reabrir operações.
 if tg_op='UPDATE' and ((tg_table_name='ew_obra_despesas' and new.status='cancelada')
   or (tg_table_name='ew_obra_faturamentos' and new.status='cancelado')
   or (tg_table_name='ew_romaneios_transferencia' and new.status='CANCELADO'))
   and new.obra_id=old.obra_id and new.empresa_id=old.empresa_id and old.status is distinct from new.status then return new;end if;
 perform 1 from public.obras o where o.id=new.obra_id and o.empresa_id=new.empresa_id and o.arquivada_em is null for share;
 if not found then raise exception 'Obra excluída ou indisponível para esta operação.';end if;
 return new;
end;$function$;
REVOKE ALL ON FUNCTION ew_compras_interna.proteger_obra_financeiro_romaneio() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION ew_compras_interna.proteger_estado_financeiro()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 IF current_user IN ('authenticated','anon') THEN
  IF TG_OP='UPDATE' THEN
   IF (NEW.status,NEW.cancelado_em,NEW.cancelado_por) IS DISTINCT FROM (OLD.status,OLD.cancelado_em,OLD.cancelado_por)
   THEN RAISE EXCEPTION 'PERMISSAO_NEGADA: altere o estado financeiro pela rotina de cancelamento ou revisão.'; END IF;
   IF OLD.status IN ('cancelada','cancelado') THEN RAISE EXCEPTION 'Documento cancelado: histórico imutável.'; END IF;
  ELSIF NEW.status IN ('cancelada','cancelado') OR NEW.cancelado_em IS NOT NULL OR NEW.cancelado_por IS NOT NULL THEN
   RAISE EXCEPTION 'PERMISSAO_NEGADA: não é possível inserir documento cancelado diretamente.';
  END IF;
 END IF;
 RETURN NEW;
END;$function$;
REVOKE ALL ON FUNCTION ew_compras_interna.proteger_estado_financeiro() FROM PUBLIC,anon,authenticated,service_role;
CREATE OR REPLACE FUNCTION public.ew_bloquear_insercao_obra_arquivada()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_obraid uuid; v_archived timestamptz;
begin
 if TG_TABLE_NAME='liberacoes_corte' then
  select obra_id into v_obraid from public.esquadrias where id=new.esquadria_id;
 else
  v_obraid:=new.obra_id;
 end if;
 if v_obraid is not null then
  -- O estoque não possui FK composta obra/empresa no catálogo atual.
  if TG_TABLE_NAME='ew_estoque_obras_movimentos' then
   select arquivada_em into v_archived from public.obras where id=v_obraid and empresa_id=new.empresa_id for share;
  else
   select arquivada_em into v_archived from public.obras where id=v_obraid for share;
  end if;
  if not found or v_archived is not null then
   raise exception 'Obra inexistente, arquivada ou de outra empresa: operação bloqueada.';
  end if;
 end if;
 return new;
end;$function$;
REVOKE ALL ON FUNCTION public.ew_bloquear_insercao_obra_arquivada() FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER ew_bloquear_arquivada BEFORE INSERT ON public.ew_estoque_obras_movimentos FOR EACH ROW EXECUTE FUNCTION public.ew_bloquear_insercao_obra_arquivada();
CREATE TRIGGER ew_destino_obra_ativa_guard BEFORE INSERT OR UPDATE ON public.ew_obra_faturamentos FOR EACH ROW EXECUTE FUNCTION ew_compras_interna.proteger_obra_financeiro_romaneio();
CREATE TRIGGER ew_estado_financeiro_guard BEFORE INSERT OR UPDATE ON public.ew_obra_faturamentos FOR EACH ROW EXECUTE FUNCTION ew_compras_interna.proteger_estado_financeiro();
