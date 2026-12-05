-- Scripts manuels PowerSync (supabase/powersync/) sur base locale jetable.
-- Les cas d'échec sont exécutés avec ON_ERROR_STOP désactivé et vérifiés via
-- LAST_ERROR_MESSAGE (chaque script est un bloc atomique unique).

create function test.last_error_contains(p_message text, p_expected text, p_label text)
returns void language plpgsql as $$
begin
  if p_message is null or position(p_expected in p_message) = 0 then
    raise exception 'ÉCHEC % : erreur attendue « % », obtenue « % »', p_label, p_expected, p_message;
  end if;
end;
$$;

-- 1. Rôle : création minimale sans mot de passe, puis contrôle à l'identique.
\ir ../powersync/01_role.sql
do $$
declare r pg_roles%rowtype;
begin
  select * into r from pg_roles where rolname = 'powersync_role';
  perform test.eq(r.rolcanlogin and r.rolreplication and r.rolbypassrls, true, 'attributs requis');
  perform test.eq(r.rolsuper or r.rolcreaterole or r.rolcreatedb or r.rolinherit, false, 'aucun droit en plus');
end;
$$;
\ir ../powersync/01_role.sql

-- Rôle existant non conforme : signalé, jamais modifié.
alter role powersync_role nobypassrls;
grant authenticated to powersync_role;
\set ON_ERROR_STOP off
\ir ../powersync/01_role.sql
\set ON_ERROR_STOP on
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'BYPASSRLS manquant', 'BYPASSRLS signalé');
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'membre de authenticated', 'appartenance signalée');
select test.eq((select rolbypassrls from pg_roles where rolname = 'powersync_role'), false, 'rôle non modifié');
revoke authenticated from powersync_role;
alter role powersync_role bypassrls;

-- 2. Publication : création, identité de réplication sauvegardée puis FULL.
\ir ../powersync/02_publication.sql
do $$
begin
  perform test.eq((select count(*) from pg_publication_tables where pubname = 'powersync'), 23::bigint, '23 tables');
  perform test.eq((select relreplident::text from pg_class where oid = 'public.business_settings'::regclass), 'f', 'FULL business_settings');
  perform test.eq((select relreplident::text from pg_class where oid = 'public.stock_balances'::regclass), 'f', 'FULL stock_balances');
  perform test.eq((select string_agg(table_name || '=' || previous_identity::text, ',' order by table_name)
    from powersync_admin.replica_identity_backup), 'business_settings=d,stock_balances=d', 'identités d''origine sauvegardées');
  perform test.eq(has_table_privilege('anon', 'powersync_admin.replica_identity_backup', 'select'), false,
    'sauvegarde non exposée');
end;
$$;
-- Rejouer : conforme, sans modification (sauvegarde d'origine conservée).
\ir ../powersync/02_publication.sql
select test.eq((select count(*) from powersync_admin.replica_identity_backup where previous_identity = 'd'),
  2::bigint, 'sauvegarde inchangée au second passage');

-- Publication divergente : tables manquantes ET en trop détectées, rien modifié.
alter publication powersync drop table public.customers;
alter publication powersync add table public.suppliers;
\set ON_ERROR_STOP off
\ir ../powersync/02_publication.sql
\set ON_ERROR_STOP on
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'tables manquantes dans la publication : customers', 'manquante');
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'tables en trop dans la publication : public.suppliers', 'en trop');
select test.eq((select count(*) from pg_publication_tables where pubname = 'powersync' and tablename = 'customers'),
  0::bigint, 'publication non modifiée');
alter publication powersync drop table public.suppliers;
alter publication powersync add table public.customers;

-- Filtre de lignes : refusé (PowerSync manquerait des données).
alter publication powersync drop table public.sales;
alter publication powersync add table public.sales where (status <> 'draft');
\set ON_ERROR_STOP off
\ir ../powersync/02_publication.sql
\set ON_ERROR_STOP on
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'filtre de lignes ou liste de colonnes sur sales', 'filtre');
alter publication powersync drop table public.sales;
alter publication powersync add table public.sales;

-- Droits trop larges hérités d'une configuration antérieure : signalés.
grant select on public.sync_receipts, public.suppliers to powersync_role;
grant insert on public.sales to powersync_role;
\set ON_ERROR_STOP off
\ir ../powersync/02_publication.sql
\set ON_ERROR_STOP on
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'lecture non nécessaire sur suppliers, sync_receipts', 'lecture en trop');
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'droits d''écriture interdits sur sales', 'écriture');
revoke select on public.sync_receipts, public.suppliers from powersync_role;
revoke insert on public.sales from powersync_role;

-- 3. Vérification en lecture seule : conforme.
\ir ../powersync/03_verify.sql

-- 4. Le rôle PowerSync lit tout (BYPASSRLS) mais n'écrit rien et n'exécute
--    aucune RPC : l'isolation dépend des filtres des Sync Streams (test 40).
-- (accès de test aux fonctions d'assertion, retiré avant le retour arrière)
grant usage on schema test to powersync_role;
grant execute on all functions in schema test to powersync_role;
set role powersync_role;
select test.eq((select count(distinct owner_id) from public.sales) >= 1, true, 'lecture possible');
select test.expect_error('insert into public.sales(owner_id) values (gen_random_uuid())', 'permission denied');
select test.expect_error('update public.stock_balances set quantity = 0', 'permission denied');
select test.expect_error('delete from public.payments', 'permission denied');
select test.expect_error('truncate public.expenses', 'permission denied');
select test.expect_error('select count(*) from public.sync_receipts', 'permission denied');
select test.expect_error('select count(*) from public.suppliers', 'permission denied');
select test.expect_error($q$ select public.apply_sync_operation(gen_random_uuid(), 'sale', gen_random_uuid(),
  'sale.post', '{}', null, now()) $q$, 'permission denied');
select test.expect_error($q$ select public.post_stock_movement(gen_random_uuid(), gen_random_uuid(), 'sale', 1,
  null, 'x', null, 'k', null) $q$, 'permission denied');
reset role;
revoke execute on all functions in schema test from powersync_role;
revoke usage on schema test from powersync_role;

-- 5. Slots : jamais supprimés par le retour arrière ; suppression ciblée seule.
select pg_create_logical_replication_slot('powersync_1_testslot', 'pgoutput');
select pg_create_logical_replication_slot('autre_outil_slot', 'pgoutput');
\set ON_ERROR_STOP off
\ir ../powersync/98_drop_slot.sql
\set ON_ERROR_STOP on
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'Aucun slot indiqué', 'nom requis');
set powersync.slot_to_drop = 'autre_outil_slot';
\set ON_ERROR_STOP off
\ir ../powersync/98_drop_slot.sql
\set ON_ERROR_STOP on
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'ne ressemble pas à un slot PowerSync', 'autre outil protégé');
set powersync.slot_to_drop = 'powersync_9_inexistant';
\set ON_ERROR_STOP off
\ir ../powersync/98_drop_slot.sql
\set ON_ERROR_STOP on
select test.last_error_contains(:'LAST_ERROR_MESSAGE', 'introuvable', 'slot inconnu');

-- 6. Retour arrière : identités restaurées à l'origine, slots intacts.
\ir ../powersync/99_rollback.sql
do $$
begin
  perform test.eq((select count(*) from pg_publication where pubname = 'powersync'), 0::bigint, 'publication retirée');
  perform test.eq((select count(*) from pg_roles where rolname = 'powersync_role'), 0::bigint, 'rôle retiré');
  perform test.eq((select relreplident::text from pg_class where oid = 'public.stock_balances'::regclass), 'd', 'identité d''origine');
  perform test.eq((select relreplident::text from pg_class where oid = 'public.business_settings'::regclass), 'd', 'identité d''origine');
  perform test.eq(to_regnamespace('powersync_admin') is null, true, 'schéma de sauvegarde retiré');
  perform test.eq((select count(*) from pg_replication_slots), 2::bigint, 'aucun slot supprimé par le retour arrière');
  perform test.eq((select count(*) from public.sales) > 0, true, 'données intactes');
end;
$$;

set powersync.slot_to_drop = 'powersync_1_testslot';
\ir ../powersync/98_drop_slot.sql
select test.eq((select string_agg(slot_name, ',') from pg_replication_slots), 'autre_outil_slot',
  'seul le slot PowerSync désigné est supprimé');
select pg_drop_replication_slot('autre_outil_slot');

-- 7. Identité d'origine non par défaut : restaurée telle quelle (pas « default »).
alter table public.stock_balances replica identity using index stock_balances_id_key;
\ir ../powersync/01_role.sql
\ir ../powersync/02_publication.sql
select test.eq((select previous_identity::text || ':' || previous_index from powersync_admin.replica_identity_backup
  where table_name = 'stock_balances'), 'i:stock_balances_id_key', 'index d''origine sauvegardé');
\ir ../powersync/99_rollback.sql
select test.eq((select relreplident::text from pg_class where oid = 'public.stock_balances'::regclass), 'i',
  'index d''identité restauré');
select test.eq((select indexrelid::regclass::text from pg_index where indrelid = 'public.stock_balances'::regclass
  and indisreplident), 'stock_balances_id_key', 'même index');
alter table public.stock_balances replica identity default;

select 'powersync setup: OK' as result;
