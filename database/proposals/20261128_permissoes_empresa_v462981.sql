-- Corrige a autorização de 9 RPCs: a flag precisa pertencer à empresa do recurso.
-- Preserva corpo, assinatura, owner e ACL; aborta se a estrutura esperada tiver mudado.
DO $patch$
DECLARE r record; f record; alvo regprocedure; antigo text; novo text; ddl text;
BEGIN
 FOR r IN SELECT * FROM (VALUES
('public.ew_cadastrar_material_manual_estoque(uuid,uuid,text,text,text,text,text,text,integer,text,numeric,text,text,uuid)','estoque.receber','p_empresa_id'),
('public.ew_cadastrar_material_manual_estoque_local(uuid,uuid,text,text,text,text,text,text,integer,text,numeric,text,text,uuid,text)','estoque.receber','p_empresa_id'),
('public.ew_cancelar_saidas_avulsas_obra(uuid,text)','romaneios.cancelar','(SELECT o.empresa_id FROM public.obras o WHERE o.id=p_obra_id)'),
('public.ew_criar_obra_estoque(uuid,text,text)','obras.importar','p_empresa_id'),
('public.ew_estornar_recebimento_nfe(uuid,uuid,text,uuid)','estoque.estornar','p_empresa_id'),
('public.ew_importar_obra_cem_precificacao(uuid,text,text,text,jsonb,jsonb,jsonb,uuid,jsonb,jsonb,jsonb)','obras.importar','p_empresa_id'),
('public.ew_listar_niveis(uuid)','niveis.gerenciar','p_empresa_id'),
('public.ew_salvar_nivel(uuid,smallint,text[])','niveis.gerenciar','p_empresa_id'),
('public.ew_submeter_nfe_almox(uuid,uuid,text,numeric,text,text,date,text,jsonb,text,uuid)','estoque.receber','p_empresa_id')
 ) AS v(assinatura,flag,empresa) LOOP
  alvo:=pg_catalog.to_regprocedure(r.assinatura);
  IF alvo IS NULL THEN RAISE EXCEPTION 'RPC ausente: %',r.assinatura; END IF;
  SELECT p.prosecdef,p.proconfig,p.prosrc,l.lanname INTO f FROM pg_catalog.pg_proc p JOIN pg_catalog.pg_language l ON l.oid=p.prolang WHERE p.oid=alvo;
  IF NOT f.prosecdef OR f.lanname<>'plpgsql' OR NOT ('search_path=""'=ANY(coalesce(f.proconfig,ARRAY[]::text[]))) THEN RAISE EXCEPTION 'RPC divergente: %',r.assinatura; END IF;
  antigo:=format('PERFORM public.ew_exigir_permissao(%L);',r.flag);
  IF (length(f.prosrc)-length(replace(f.prosrc,antigo,'')))/length(antigo)<>1 THEN RAISE EXCEPTION 'Ponto de autorização divergente: %',r.assinatura; END IF;
  novo:=format('IF NOT coalesce(public.ew_pode(%s,%L),false) THEN RAISE EXCEPTION %L USING ERRCODE=''42501''; END IF;',r.empresa,r.flag,'PERMISSAO_NEGADA: '||r.flag);
  ddl:=pg_catalog.pg_get_functiondef(alvo);
  IF (length(ddl)-length(replace(ddl,antigo,'')))/length(antigo)<>1 THEN RAISE EXCEPTION 'Definição divergente: %',r.assinatura; END IF;
  EXECUTE replace(ddl,antigo,novo);
 END LOOP;
END; $patch$;
