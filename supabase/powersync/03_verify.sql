-- PowerSync — vérification en LECTURE SEULE (à exécuter avant d'activer, puis
-- après connexion de l'instance). Ne modifie rien. Échoue avec la liste des
-- anomalies, sinon affiche un état récapitulatif (notices).

do $$
declare
  v_expected text[] := array[
    'audit_logs', 'business_settings', 'customers', 'expense_categories',
    'expenses', 'inventory_items', 'inventory_sessions', 'order_items',
    'orders', 'payments', 'product_categories', 'product_units', 'product_variants',
    'products', 'profiles', 'purchase_items', 'purchases', 'sale_items',
    'sale_return_items', 'sale_returns', 'sales', 'stock_balances',
    'stock_movements'];
  v_role pg_catalog.pg_roles%rowtype;
  v_problems text[] := array[]::text[];
  v_list text;
  v_slot record;
begin
  if pg_catalog.current_setting('wal_level') <> 'logical' then
    v_problems := v_problems || 'wal_level doit valoir logical (Supabase : activé par défaut)'::text;
  end if;

  select * into v_role from pg_catalog.pg_roles where rolname = 'powersync_role';
  if not found then
    v_problems := v_problems || 'powersync_role absent'::text;
  else
    if not (v_role.rolcanlogin and v_role.rolreplication and v_role.rolbypassrls) then
      v_problems := v_problems || 'powersync_role : LOGIN, REPLICATION et BYPASSRLS requis'::text;
    end if;
    if v_role.rolsuper or v_role.rolcreaterole or v_role.rolcreatedb then
      v_problems := v_problems || 'powersync_role : droits excessifs (SUPERUSER/CREATEROLE/CREATEDB)'::text;
    end if;
    if exists (select 1 from pg_catalog.pg_auth_members where member = v_role.oid) then
      v_problems := v_problems || 'powersync_role est membre d''un autre rôle'::text;
    end if;
  end if;

  select string_agg(t, ', ') into v_list from pg_catalog.unnest(v_expected) t
  where v_role.oid is not null and not pg_catalog.has_table_privilege('powersync_role', 'public.' || t, 'SELECT');
  if v_list is not null then
    v_problems := v_problems || ('lecture manquante : ' || v_list);
  end if;
  select string_agg(c.relname, ', ') into v_list
  from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where v_role.oid is not null and n.nspname = 'public' and c.relkind in ('r', 'p')
    and (pg_catalog.has_table_privilege('powersync_role', c.oid,
           'INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER')
         or (c.relname <> all (v_expected)
             and pg_catalog.has_table_privilege('powersync_role', c.oid, 'SELECT')));
  if v_list is not null then
    v_problems := v_problems || ('droits en trop : ' || v_list);
  end if;
  if v_role.oid is not null and pg_catalog.has_function_privilege('powersync_role',
       'public.apply_sync_operation(uuid, text, uuid, text, jsonb, text, timestamptz)', 'EXECUTE') then
    v_problems := v_problems || 'powersync_role peut exécuter apply_sync_operation'::text;
  end if;

  if not exists (select 1 from pg_catalog.pg_publication where pubname = 'powersync') then
    v_problems := v_problems || 'publication powersync absente'::text;
  else
    select string_agg(t, ', ') into v_list from (
      (select t from pg_catalog.unnest(v_expected) t
       except select tablename from pg_catalog.pg_publication_tables where pubname = 'powersync')
      union all
      (select tablename from pg_catalog.pg_publication_tables where pubname = 'powersync'
       except select t from pg_catalog.unnest(v_expected) t)) d;
    if v_list is not null then
      v_problems := v_problems || ('publication différente des 22 tables attendues : ' || v_list);
    end if;
  end if;

  select string_agg(c.relname, ', ') into v_list
  from pg_catalog.pg_class c
  where c.oid in ('public.business_settings'::regclass, 'public.stock_balances'::regclass)
    and c.relreplident <> 'f';
  if v_list is not null then
    v_problems := v_problems || ('identité de réplication FULL attendue : ' || v_list);
  end if;

  if pg_catalog.cardinality(v_problems) > 0 then
    raise exception 'Vérification PowerSync : % anomalie(s) : %',
      pg_catalog.cardinality(v_problems), pg_catalog.array_to_string(v_problems, ' | ');
  end if;

  raise notice 'Vérification PowerSync : conforme.';
  raise notice 'max_slot_wal_keep_size = % (limite le WAL retenu par un slot inactif)',
    pg_catalog.current_setting('max_slot_wal_keep_size');
  for v_slot in
    select slot_name, active, plugin,
      pg_catalog.pg_size_pretty(pg_catalog.pg_wal_lsn_diff(pg_catalog.pg_current_wal_lsn(), restart_lsn)) as retained
    from pg_catalog.pg_replication_slots
    where database = pg_catalog.current_database()
    order by slot_name
  loop
    raise notice 'slot % : %, plugin %, WAL retenu %', v_slot.slot_name,
      case when v_slot.active then 'actif' else 'inactif' end, v_slot.plugin, v_slot.retained;
  end loop;
end;
$$;
