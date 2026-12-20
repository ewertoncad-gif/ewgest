DO $migration$
DECLARE
  alvo regprocedure := 'public.cancelar_romaneio_com_estorno(uuid,text)'::regprocedure;
  ddl text := pg_get_functiondef(alvo);
  anterior text := 'length(v_motivo) NOT BETWEEN 10 AND 400';
  novo text := 'length(v_motivo) NOT BETWEEN 5 AND 400';
BEGIN
  IF strpos(ddl,novo)>0 AND strpos(ddl,anterior)=0 THEN RETURN; END IF;
  IF strpos(ddl,anterior)=0 OR strpos(ddl,'com 10 a 400 caracteres.')=0 THEN
    RAISE EXCEPTION 'Validação do romaneio divergente. Revisar antes de aplicar.';
  END IF;
  EXECUTE replace(replace(ddl,anterior,novo),'com 10 a 400 caracteres.','com 5 a 400 caracteres.');
END
$migration$;
