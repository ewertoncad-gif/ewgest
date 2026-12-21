-- Exclusivo da base descartável da CI: valida equivalência código+descrição, identificação automática
-- de modulações (casos SPLITNATV02 e EA2/EA5 da ESSENCE) e bloqueio contra duplicidades/ambiguidade.
\ir ../database/proposals/20261220_tipologia_cem_equivalencia_modulacoes.sql
DO $$
DECLARE
 emp uuid:='10000000-0000-0000-0000-000000000001';
 obra_essence uuid:=gen_random_uuid();
 t_split uuid:=gen_random_uuid();
 m_split_2 uuid:=gen_random_uuid();
 m_split_3 uuid:=gen_random_uuid();
 t_ess uuid:=gen_random_uuid();
 m_ess_1 uuid:=gen_random_uuid();
 m_ess_2 uuid:=gen_random_uuid();
 e_split_ok uuid:=gen_random_uuid();
 e_ess_ea2_ok uuid:=gen_random_uuid();
 e_ess_ea5_ok uuid:=gen_random_uuid();
 e_ess_ea2_local uuid:=gen_random_uuid();
 e_ess_ea5_local uuid:=gen_random_uuid();
 e_split_div uuid:=gen_random_uuid();
 e_split_dup uuid:=gen_random_uuid();
BEGIN
 PERFORM set_config('test.uid',gen_random_uuid()::text,true);

 -- Caso 1: SPLITNATV02 com múltiplas modulações (2 e 3 módulos) e variação de escrita (acento/caixa/plural)
 INSERT INTO public.tipologias(id,empresa_id,codigo,descricao)
 VALUES(t_split,emp,'SPLITNATV02','SPLIT NATURAL 2 MÓDULO(S) - VENEZIANA');
 INSERT INTO public.tipologias_modulacoes(id,empresa_id,tipologia_principal_id,descricao,quantidade_modulos)
 VALUES
  (m_split_2,emp,t_split,'SPLIT NATURAL 2 MÓDULO(S) - VENEZIANA',2),
  (m_split_3,emp,t_split,'SPLIT NATURAL 3 MÓDULO(S) - VENEZIANA',3);

 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,rotulo_tipologia_relatorio,descricao)
 VALUES(e_split_ok,emp,obra_essence,'ESQ1','splitnatv02','Split Natural 2 Modulos - Veneziana');

 IF NOT EXISTS(SELECT 1 FROM public.esquadrias WHERE id=e_split_ok AND tipologia_id=t_split AND modulacao_id=m_split_2) THEN
  RAISE EXCEPTION 'SPLITNATV02 equivalente (2 módulos) deveria vincular automaticamente à modulação m_split_2';
 END IF;

 -- Divergência de quantidade explícita (4 módulos não cadastrado) deve permanecer pendente
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,rotulo_tipologia_relatorio,descricao)
 VALUES(e_split_div,emp,obra_essence,'ESQ2','SPLITNATV02','SPLIT NATURAL 4 MÓDULO(S) - VENEZIANA');
 IF EXISTS(SELECT 1 FROM public.esquadrias WHERE id=e_split_div AND (tipologia_id IS NOT NULL OR modulacao_id IS NOT NULL)) THEN
  RAISE EXCEPTION 'SPLITNATV02 com 4 módulos inexistente não pode vincular indevidamente';
 END IF;

 -- Caso 2: ESSENCE (EA2 e EA5) — código local EA isolado NUNCA vincula; com código técnico real + descrição/módulos equivalentes vincula à modulação exata
 INSERT INTO public.tipologias(id,empresa_id,codigo,descricao)
 VALUES(t_ess,emp,'ESS-GRD01','GRADIL ESSENCE 2 MÓDULO(S) - LINHA GOLD');
 INSERT INTO public.tipologias_modulacoes(id,empresa_id,tipologia_principal_id,descricao,quantidade_modulos)
 VALUES
  (m_ess_1,emp,t_ess,'GRADIL ESSENCE 2 MÓDULO(S) - LINHA GOLD',2),
  (m_ess_2,emp,t_ess,'GRADIL ESSENCE 5 MÓDULO(S) - LINHA GOLD',5);

 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,rotulo_tipologia_relatorio,descricao)
 VALUES
  (e_ess_ea2_ok,emp,obra_essence,'EA2','ESS-GRD01','GRADIL ESSENCE 2 MODULOS - LINHA GOLD'),
  (e_ess_ea5_ok,emp,obra_essence,'EA5','ESS-GRD01','GRADIL ESSENCE 5 MODULO(S) - LINHA GOLD'),
  (e_ess_ea2_local,emp,obra_essence,'EA2','EA2','GRADIL ESSENCE 2 MODULOS - LINHA GOLD'),
  (e_ess_ea5_local,emp,obra_essence,'EA5','EA5','GRADIL ESSENCE 5 MODULO(S) - LINHA GOLD');

 IF NOT EXISTS(SELECT 1 FROM public.esquadrias WHERE id=e_ess_ea2_ok AND tipologia_id=t_ess AND modulacao_id=m_ess_1) THEN
  RAISE EXCEPTION 'EA2 ESSENCE com referência técnica equivalente deveria vincular a m_ess_1';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.esquadrias WHERE id=e_ess_ea5_ok AND tipologia_id=t_ess AND modulacao_id=m_ess_2) THEN
  RAISE EXCEPTION 'EA5 ESSENCE com referência técnica equivalente deveria vincular a m_ess_2';
 END IF;
 IF EXISTS(SELECT 1 FROM public.esquadrias WHERE id IN (e_ess_ea2_local,e_ess_ea5_local) AND (tipologia_id IS NOT NULL OR modulacao_id IS NOT NULL)) THEN
  RAISE EXCEPTION 'Referência local EA2/EA5 isolada nunca pode vincular automaticamente';
 END IF;

 -- Caso 3: Duplicidade real de modulação equivalente na mesma família deve bloquear vínculo automático (ambiguidade)
 INSERT INTO public.tipologias_modulacoes(empresa_id,tipologia_principal_id,descricao,quantidade_modulos)
 VALUES(emp,t_split,'SPLIT NATURAL 2 MODULOS - VENEZIANA',2);
 INSERT INTO public.esquadrias(id,empresa_id,obra_id,codigo,rotulo_tipologia_relatorio,descricao)
 VALUES(e_split_dup,emp,obra_essence,'ESQ3','SPLITNATV02','SPLIT NATURAL 2 MÓDULO(S) - VENEZIANA');
 IF EXISTS(SELECT 1 FROM public.esquadrias WHERE id=e_split_dup AND (tipologia_id IS NOT NULL OR modulacao_id IS NOT NULL)) THEN
  RAISE EXCEPTION 'Família com modulação duplicada deve permanecer pendente para revisão';
 END IF;

 -- Conferência de auditoria: exatamente 3 vínculos automáticos registrados nesta obra
 IF (SELECT count(*) FROM ew_tipologias_interna.vinculos_exatos WHERE obra_id=obra_essence)<>3 THEN
  RAISE EXCEPTION 'Contagem de auditoria em vinculos_exatos divergente para ESSENCE/SPLITNATV02';
 END IF;
END $$;
