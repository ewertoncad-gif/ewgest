-- Exclusivo da base descartável da CI
ALTER TABLE public.esquadrias ADD COLUMN codigo text, ADD COLUMN rotulo_tipologia_relatorio text;
ALTER TABLE public.tipologias ADD COLUMN quantidade_modulos integer;
\ir ../database/proposals/20261220_tipologia_cem_exata.sql
DO $$
DECLARE
 emp uuid:='10000000-0000-0000-0000-000000000001';
 t uuid:=gen_random_uuid(); m uuid:=gen_random_uuid(); obra uuid:=gen_random_uuid();
 d text:='JANELA DE CORRER - 2 FOLHAS - LINHA GOLD SLIM - HYDRO';
 c text:='GOLS-JCR200'; e uuid:=gen_random_uuid();
BEGIN
 PERFORM set_config('test.uid',gen_random_uuid()::text,true);
 INSERT INTO public.tipologias(id,empresa_id,codigo,descricao) VALUES(t,emp,c,d);
 INSERT INTO public.tipologias_modulacoes(id,empresa_id,tipologia_principal_id,descricao) VALUES(m,emp,t,d);
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,rotulo_tipologia_relatorio,descricao)
 VALUES(e,emp,obra,'EA2',c,d),(gen_random_uuid(),emp,obra,'EA3','EA3',d),
 (gen_random_uuid(),emp,obra,'EA4',c,lower(d)),(gen_random_uuid(),emp,obra,'EA5',c||'A',d),
 (gen_random_uuid(),gen_random_uuid(),obra,'EA6',c,d);
 IF NOT EXISTS(SELECT FROM public.esquadrias WHERE id=e AND tipologia_id=t AND modulacao_id=m) THEN RAISE EXCEPTION 'faltou vínculo'; END IF;
 UPDATE public.tipologias_modulacoes SET quantidade_modulos=3 WHERE id=m;
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,rotulo_tipologia_relatorio,descricao,quantidade_modulos)
 VALUES(gen_random_uuid(),emp,obra,'EA7',c,d,4);
 INSERT INTO public.tipologias_modulacoes(empresa_id,tipologia_principal_id,descricao) VALUES(emp,t,d);
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,rotulo_tipologia_relatorio,descricao)
 VALUES(gen_random_uuid(),emp,obra,'EA8',c,d);
 IF EXISTS(SELECT FROM public.esquadrias WHERE obra_id=obra AND id<>e AND (tipologia_id IS NOT NULL OR modulacao_id IS NOT NULL))
 OR (SELECT count(*) FROM ew_tipologias_interna.vinculos_exatos WHERE obra_id=obra)<>1 THEN RAISE EXCEPTION 'vínculo indevido ou auditoria ausente'; END IF;
END $$;
