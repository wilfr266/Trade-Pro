-- PowerSync — retour arrière (À EXÉCUTER MANUELLEMENT).
-- Annule 01 et 02 : publication, droits, rôle, identité de réplication
-- d'origine. Aucune donnée métier n'est touchée ; l'application continue avec
-- sa synchronisation existante. Bloc unique et atomique.
--
-- Avant : déconnectez la base dans le tableau de bord PowerSync. Ce script ne
-- supprime AUCUN slot de réplication : il les liste ; utilisez 98_drop_slot.sql
-- pour supprimer le slot PowerSync par son nom exact.

do $$
declare
  v_backup record;
  v_slot record;
  v_restored int := 0;
begin
  if exists (
    select 1 from pg_catalog.pg_stat_activity where usename = 'powersync_role'
  ) then
    raise exception 'powersync_role est encore connecté : déconnectez la base dans le tableau de bord PowerSync, puis réessayez. Rien n''a été modifié.';
  end if;

  drop publication if exists powersync;

  -- Identité de réplication : restaurée exactement à partir de la sauvegarde
  -- faite par 02_publication.sql. Sans sauvegarde, rien n'est deviné.
  if pg_catalog.to_regclass('powersync_admin.replica_identity_backup') is not null then
    for v_backup in select * from powersync_admin.replica_identity_backup loop
      if v_backup.previous_identity = 'd' then
        execute pg_catalog.format('alter table public.%I replica identity default', v_backup.table_name);
      elsif v_backup.previous_identity = 'f' then
        execute pg_catalog.format('alter table public.%I replica identity full', v_backup.table_name);
      elsif v_backup.previous_identity = 'n' then
        execute pg_catalog.format('alter table public.%I replica identity nothing', v_backup.table_name);
      elsif v_backup.previous_identity = 'i' then
        if pg_catalog.to_regclass(v_backup.previous_index) is null then
          raise exception 'Index d''identité d''origine % introuvable pour % : rien n''a été modifié.',
            v_backup.previous_index, v_backup.table_name;
        end if;
        execute pg_catalog.format('alter table public.%I replica identity using index %s',
          v_backup.table_name,
          pg_catalog.quote_ident(pg_catalog.split_part(v_backup.previous_index, '.', -1)));
      end if;
      v_restored := v_restored + 1;
    end loop;
    drop table powersync_admin.replica_identity_backup;
    drop schema if exists powersync_admin;
  else
    raise notice 'Aucune sauvegarde d''identité de réplication : identités laissées telles quelles.';
  end if;

  if exists (select 1 from pg_catalog.pg_roles where rolname = 'powersync_role') then
    execute 'revoke all on all tables in schema public from powersync_role';
    execute 'revoke usage on schema public from powersync_role';
    execute 'drop role powersync_role';
  end if;

  raise notice 'Retour arrière effectué : publication et rôle retirés, % identité(s) restaurée(s).', v_restored;
  for v_slot in
    select slot_name, active from pg_catalog.pg_replication_slots
    where database = pg_catalog.current_database() and slot_name like 'powersync\_%'
  loop
    raise notice 'Slot % encore présent (%) : à supprimer avec 98_drop_slot.sql.',
      v_slot.slot_name, case when v_slot.active then 'actif' else 'inactif' end;
  end loop;
end;
$$;
