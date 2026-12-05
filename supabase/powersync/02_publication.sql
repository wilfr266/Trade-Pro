-- PowerSync — étape 2 : droits, identité de réplication, publication
-- (À EXÉCUTER MANUELLEMENT après 01_role.sql et 1b). Hors de
-- supabase/migrations : jamais appliqué par `supabase db push`.
-- Bloc unique et atomique : toute anomalie annule l'ensemble et indique la
-- correction exacte. Aucun objet existant n'est modifié silencieusement.
-- Aucune donnée métier n'est modifiée. Retour arrière : 99_rollback.sql.

do $$
declare
  -- Les 23 tables lues par l'application (powersync/sync-streams.yaml).
  v_expected text[] := array[
    'audit_logs', 'business_settings', 'customers', 'expense_categories',
    'expenses', 'inventory_items', 'inventory_sessions', 'order_items',
    'orders', 'payments', 'product_categories', 'product_units', 'product_variants',
    'products', 'profiles', 'purchase_items', 'purchases', 'sale_items',
    'sale_return_items', 'sale_returns', 'sales', 'stock_balances',
    'stock_movements'];
  -- Tables dont la clé primaire n'est pas `id` (voir POWERSYNC.md §5).
  v_full_identity text[] := array['business_settings', 'stock_balances'];
  v_problems text[] := array[]::text[];
  v_list text;
  v_table text;
  v_publication pg_catalog.pg_publication%rowtype;
  v_index text;
begin
  -- 1. Préalables.
  if not exists (select 1 from pg_catalog.pg_roles where rolname = 'powersync_role') then
    raise exception 'powersync_role absent : exécutez d''abord 01_role.sql.';
  end if;
  select string_agg(t, ', ') into v_list
  from pg_catalog.unnest(v_expected) t
  where pg_catalog.to_regclass('public.' || t) is null;
  if v_list is not null then
    raise exception 'Tables attendues introuvables : %. Appliquez d''abord les migrations.', v_list;
  end if;

  -- 2. Droits existants de powersync_role : lecture seule, tables attendues
  --    seulement (une configuration antérieure, ex. « GRANT SELECT ON ALL
  --    TABLES », serait trop large).
  select string_agg(c.relname, ', ' order by c.relname) into v_list
  from pg_catalog.pg_class c
  join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p', 'v', 'm', 'f')
    and c.relname <> all (v_expected)
    and pg_catalog.has_table_privilege('powersync_role', c.oid, 'SELECT');
  if v_list is not null then
    v_problems := v_problems || pg_catalog.format(
      'lecture non nécessaire sur %s : REVOKE SELECT ON %s FROM powersync_role;',
      v_list, (select string_agg('public.' || x, ', ')
               from pg_catalog.unnest(pg_catalog.string_to_array(v_list, ', ')) x));
  end if;
  select string_agg(c.relname, ', ' order by c.relname) into v_list
  from pg_catalog.pg_class c
  join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p')
    and pg_catalog.has_table_privilege('powersync_role', c.oid,
      'INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER');
  if v_list is not null then
    v_problems := v_problems || pg_catalog.format(
      'droits d''écriture interdits sur %s : REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON <tables> FROM powersync_role;',
      v_list);
  end if;
  if exists (
    select 1 from pg_catalog.pg_default_acl d,
      lateral pg_catalog.aclexplode(d.defaclacl) a
    where a.grantee = (select oid from pg_catalog.pg_roles where rolname = 'powersync_role')
  ) then
    v_problems := v_problems ||
      'privilèges par défaut accordés à powersync_role : ALTER DEFAULT PRIVILEGES IN SCHEMA public REVOKE ALL ON TABLES FROM powersync_role;'::text;
  end if;

  -- 3. Publication existante : comparée, jamais modifiée.
  select * into v_publication from pg_catalog.pg_publication where pubname = 'powersync';
  if found then
    if v_publication.puballtables then
      v_problems := v_problems ||
        'publication FOR ALL TABLES (trop large) : DROP PUBLICATION powersync; puis relancer ce script'::text;
    else
      select string_agg(t, ', ' order by t) into v_list
      from pg_catalog.unnest(v_expected) t
      where t not in (select tablename from pg_catalog.pg_publication_tables
                      where pubname = 'powersync' and schemaname = 'public');
      if v_list is not null then
        v_problems := v_problems || pg_catalog.format(
          'tables manquantes dans la publication : %s (ALTER PUBLICATION powersync ADD TABLE ...)', v_list);
      end if;
      select string_agg(schemaname || '.' || tablename, ', ' order by tablename) into v_list
      from pg_catalog.pg_publication_tables
      where pubname = 'powersync'
        and (schemaname <> 'public' or tablename <> all (v_expected));
      if v_list is not null then
        v_problems := v_problems || pg_catalog.format(
          'tables en trop dans la publication : %s (ALTER PUBLICATION powersync DROP TABLE ...)', v_list);
      end if;
    end if;
    if not (v_publication.pubinsert and v_publication.pubupdate
            and v_publication.pubdelete and v_publication.pubtruncate) then
      v_problems := v_problems ||
        'opérations publiées incomplètes : ALTER PUBLICATION powersync SET (publish = ''insert, update, delete, truncate'');'::text;
    end if;
    select string_agg(c.relname, ', ') into v_list
    from pg_catalog.pg_publication_rel pr
    join pg_catalog.pg_class c on c.oid = pr.prrelid
    where pr.prpubid = v_publication.oid
      and (pr.prqual is not null or pr.prattrs is not null);
    if v_list is not null then
      v_problems := v_problems || pg_catalog.format(
        'filtre de lignes ou liste de colonnes sur %s : PowerSync manquerait des données', v_list);
    end if;
  end if;

  if pg_catalog.cardinality(v_problems) > 0 then
    raise exception 'Configuration PowerSync non conforme (aucune modification faite) : %',
      pg_catalog.array_to_string(v_problems, ' | ');
  end if;

  -- 4. Sauvegarde de l'identité de réplication d'origine (pour un retour
  --    arrière exact), dans un schéma non exposé par l'API.
  create schema if not exists powersync_admin;
  revoke all on schema powersync_admin from public;
  create table if not exists powersync_admin.replica_identity_backup (
    table_name text primary key,
    previous_identity "char" not null,
    previous_index text,
    recorded_at timestamptz not null default pg_catalog.now()
  );
  revoke all on powersync_admin.replica_identity_backup from public;

  foreach v_table in array v_full_identity loop
    if not exists (select 1 from powersync_admin.replica_identity_backup where table_name = v_table) then
      select i.indexrelid::regclass::text into v_index
      from pg_catalog.pg_index i
      where i.indrelid = ('public.' || v_table)::regclass and i.indisreplident;
      insert into powersync_admin.replica_identity_backup(table_name, previous_identity, previous_index)
      select v_table, c.relreplident, v_index
      from pg_catalog.pg_class c where c.oid = ('public.' || v_table)::regclass;
    end if;
    execute pg_catalog.format('alter table public.%I replica identity full', v_table);
  end loop;

  -- 5. Lecture seule sur les tables attendues.
  grant usage on schema public to powersync_role;
  foreach v_table in array v_expected loop
    execute pg_catalog.format('grant select on public.%I to powersync_role', v_table);
  end loop;

  -- 6. Publication (nom imposé par PowerSync), créée seulement si absente.
  if v_publication.oid is null then
    execute 'create publication powersync for table '
      || (select string_agg(pg_catalog.format('public.%I', t), ', ') from pg_catalog.unnest(v_expected) t);
    raise notice 'Publication powersync créée (22 tables).';
  else
    raise notice 'Publication powersync existante vérifiée : conforme, non modifiée.';
  end if;
end;
$$;
