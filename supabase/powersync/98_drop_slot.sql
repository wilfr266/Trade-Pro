-- PowerSync — suppression d'UN slot de réplication (À EXÉCUTER MANUELLEMENT,
-- seulement après avoir déconnecté l'instance dans le tableau de bord).
--
-- Un slot inactif oublié empêche PostgreSQL de libérer son journal (WAL) et
-- peut remplir le disque. Mais la commande générique « supprimer tous les
-- slots inactifs » toucherait aussi les slots d'autres outils : ce script ne
-- supprime qu'un slot désigné par son NOM EXACT, après contrôles.
--
-- 1. Repérez le nom (03_verify.sql ou : SELECT slot_name, active FROM
--    pg_replication_slots;). Les slots PowerSync ressemblent à
--    powersync_<n>_<code> ; un second slot peut exister brièvement pendant le
--    déploiement d'une nouvelle version des Sync Streams.
-- 2. Dans la même exécution, indiquez-le puis lancez le bloc :
--      SET powersync.slot_to_drop = 'powersync_1_xxxxxxxx';

do $$
declare
  v_name text := nullif(pg_catalog.current_setting('powersync.slot_to_drop', true), '');
  v_slot record;
begin
  if v_name is null then
    raise exception 'Aucun slot indiqué : exécutez d''abord SET powersync.slot_to_drop = ''<nom exact>''; (rien n''a été supprimé).';
  end if;
  if v_name not like 'powersync\_%' then
    raise exception 'Le slot % ne ressemble pas à un slot PowerSync : refus (rien n''a été supprimé).', v_name;
  end if;
  select * into v_slot from pg_catalog.pg_replication_slots where slot_name = v_name;
  if not found then
    raise exception 'Slot % introuvable : rien n''a été supprimé.', v_name;
  end if;
  if v_slot.active then
    raise exception 'Slot % encore actif (PowerSync connecté) : déconnectez l''instance puis réessayez. Rien n''a été supprimé.', v_name;
  end if;
  if v_slot.slot_type <> 'logical' or v_slot.plugin <> 'pgoutput'
     or v_slot.database is distinct from pg_catalog.current_database() then
    raise exception 'Slot % : type, extension ou base inattendus (% / % / %) : refus.',
      v_name, v_slot.slot_type, v_slot.plugin, v_slot.database;
  end if;
  perform pg_catalog.pg_drop_replication_slot(v_name);
  raise notice 'Slot % supprimé. Aucun autre slot n''a été touché.', v_name;
end;
$$;

reset powersync.slot_to_drop;
