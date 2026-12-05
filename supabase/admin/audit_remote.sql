-- AUDIT EN LECTURE SEULE du projet Supabase (Tome 5, phase 1).
-- À exécuter par l'administrateur dans Supabase > SQL Editor.
-- Ne modifie rien : une fonction TEMPORAIRE (pg_temp, disparaît en fin de
-- session) produit un tableau domaine / contrôle / statut / détail.
-- Statuts : OK, ÉCHEC (à corriger), INFO (à lire).

create or replace function pg_temp.audit_shop()
returns table (domaine text, controle text, statut text, detail text)
language plpgsql
as $$
declare
  v_expected_migrations text[] := array[
    '20261117000100', '20261117000200', '20261119000100', '20261120000100'];
  v_tables text[] := array[
    'audit_logs', 'business_settings', 'customers', 'document_sequences',
    'expense_categories', 'expenses', 'inventory_items', 'inventory_sessions',
    'order_items', 'orders', 'payments', 'product_categories', 'product_units',
    'product_variants', 'products', 'profiles', 'purchase_items', 'purchases',
    'sale_items', 'sale_return_items', 'sale_returns', 'sales', 'stock_balances',
    'stock_locations', 'stock_movements', 'suppliers', 'sync_receipts'];
  v_views text[] := array[
    'v_variant_stock', 'v_product_stock', 'v_stock_valuation', 'v_orders_board',
    'v_receivables', 'v_customer_balances', 'v_order_events'];
  v_columns text[][] := array[
    ['stock_balances', 'variant_id'], ['stock_movements', 'variant_id'],
    ['stock_movements', 'operation_id'], ['sale_items', 'variant_id'],
    ['purchase_items', 'variant_id'], ['inventory_items', 'variant_id'],
    ['payments', 'order_id'], ['payments', 'updated_at'], ['sales', 'order_id'],
    ['sales', 'due_date'], ['sales', 'cancel_reason'], ['purchases', 'supplier_name'],
    ['business_settings', 'payment_reminder_days']];
  v_list text;
  v_found text[];
  i int;
begin
  -- 1. Historique des migrations (table tenue par le CLI Supabase).
  if pg_catalog.to_regclass('supabase_migrations.schema_migrations') is null then
    return query select 'Migrations', 'Historique', 'INFO',
      'Table supabase_migrations.schema_migrations absente : migrations appliquées hors CLI (SQL Editor). Se fier aux contrôles de structure ci-dessous.';
  else
    execute 'select array_agg(version::text order by version) from supabase_migrations.schema_migrations'
      into v_found;
    return query select 'Migrations', 'Versions appliquées', 'INFO',
      coalesce(pg_catalog.array_to_string(v_found, ', '), 'aucune');
    select string_agg(m, ', ') into v_list
    from pg_catalog.unnest(v_expected_migrations) m where m <> all (coalesce(v_found, '{}'));
    return query select 'Migrations', 'Migrations du projet présentes',
      case when v_list is null then 'OK' else 'ÉCHEC' end,
      coalesce('Manquantes : ' || v_list, 'Les 4 migrations sont enregistrées.');
    select string_agg(m, ', ') into v_list
    from pg_catalog.unnest(v_found) m where m <> all (v_expected_migrations);
    return query select 'Migrations', 'Versions inconnues du dépôt',
      case when v_list is null then 'OK' else 'INFO' end,
      coalesce(v_list, 'Aucune.');
  end if;

  -- 2. Tables, colonnes et vues.
  select string_agg(t, ', ') into v_list from pg_catalog.unnest(v_tables) t
  where pg_catalog.to_regclass('public.' || t) is null;
  return query select 'Structure', '27 tables', case when v_list is null then 'OK' else 'ÉCHEC' end,
    coalesce('Absentes : ' || v_list, 'Toutes présentes.');
  v_list := null;
  for i in 1 .. pg_catalog.array_length(v_columns, 1) loop
    if not exists (select 1 from information_schema.columns
                   where table_schema = 'public' and table_name = v_columns[i][1]
                     and column_name = v_columns[i][2]) then
      v_list := concat_ws(', ', v_list, v_columns[i][1] || '.' || v_columns[i][2]);
    end if;
  end loop;
  return query select 'Structure', 'Colonnes de la migration 3', case when v_list is null then 'OK' else 'ÉCHEC' end,
    coalesce('Absentes : ' || v_list, 'Toutes présentes.');
  select string_agg(v, ', ') into v_list from pg_catalog.unnest(v_views) v
  where pg_catalog.to_regclass('public.' || v) is null;
  return query select 'Structure', 'Vues (dont v_order_events)', case when v_list is null then 'OK' else 'ÉCHEC' end,
    coalesce('Absentes : ' || v_list, 'Toutes présentes.');
  select string_agg(c.relname, ', ') into v_list
  from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relname = any (v_views)
    and not coalesce(c.reloptions @> array['security_invoker=true'], false);
  return query select 'Sécurité', 'Vues en security_invoker', case when v_list is null then 'OK' else 'ÉCHEC' end,
    coalesce('Sans security_invoker : ' || v_list, 'La RLS de l''utilisateur s''applique aux vues.');
  return query select 'Structure', 'Contrôle du chemin des photos (migration 4)',
    case when exists (select 1 from pg_catalog.pg_constraint where conname = 'products_image_path_owner_check')
      then 'OK' else 'ÉCHEC' end, 'products_image_path_owner_check';

  -- 3. Fonctions : présence et version (dates d'opération ajoutées en fin de Tome 2).
  return query select 'Fonctions', f.label,
    case when pg_catalog.to_regprocedure(f.signature) is null then 'ÉCHEC' else 'OK' end, f.signature
  from (values
    ('financial_summary', 'public.financial_summary(date, date)'),
    ('daily_financials', 'public.daily_financials(date, date)'),
    ('apply_sync_operation', 'public.apply_sync_operation(uuid, text, uuid, text, jsonb, text, timestamp with time zone)')
  ) f(label, signature);
  return query select 'Fonctions', 'Version finale de la migration 3',
    case when bool_and(p.prosrc like '%' || f.key || '%') then 'OK' else 'ÉCHEC' end,
    'apply_sale_cancel/apply_order_cancel lisent cancelled_at ; apply_sale_return lit returned_at'
  from (values ('apply_sale_cancel', 'cancelled_at'), ('apply_order_cancel', 'cancelled_at'),
               ('apply_sale_return', 'returned_at')) f(name, key)
  left join pg_catalog.pg_proc p on p.proname = f.name
    and p.pronamespace = 'public'::regnamespace;
  select string_agg(p.proname, ', ' order by p.proname) into v_list
  from pg_catalog.pg_proc p
  where p.pronamespace = 'public'::regnamespace
    and pg_catalog.has_function_privilege('authenticated', p.oid, 'EXECUTE')
    and p.proname not in ('apply_sync_operation', 'financial_summary', 'daily_financials',
                          'shop_timezone', 'shop_today');
  return query select 'Sécurité', 'Fonctions exécutables par authenticated',
    case when v_list is null then 'OK' else 'ÉCHEC' end,
    coalesce('Hors liste blanche : ' || v_list, 'Liste blanche respectée.');
  select string_agg(p.proname, ', ') into v_list
  from pg_catalog.pg_proc p
  where p.pronamespace = 'public'::regnamespace
    and pg_catalog.has_function_privilege('anon', p.oid, 'EXECUTE');
  return query select 'Sécurité', 'Aucune fonction pour anon',
    case when v_list is null then 'OK' else 'ÉCHEC' end, coalesce(v_list, 'Aucune.');

  -- 4. RLS et droits.
  select string_agg(c.relname, ', ') into v_list
  from pg_catalog.pg_class c where c.relnamespace = 'public'::regnamespace
    and c.relkind = 'r' and not c.relrowsecurity;
  return query select 'Sécurité', 'RLS activée sur toutes les tables',
    case when v_list is null then 'OK' else 'ÉCHEC' end, coalesce('Sans RLS : ' || v_list, 'Oui.');
  select string_agg(c.relname, ', ') into v_list
  from pg_catalog.pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
    and not exists (select 1 from pg_catalog.pg_policy po where po.polrelid = c.oid);
  return query select 'Sécurité', 'Politique sur chaque table',
    case when v_list is null then 'OK' else 'ÉCHEC' end, coalesce('Sans politique : ' || v_list, 'Oui.');
  select string_agg(c.relname, ', ') into v_list
  from pg_catalog.pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'v')
    and pg_catalog.has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE, TRUNCATE');
  return query select 'Sécurité', 'Aucun accès anon aux tables et vues',
    case when v_list is null then 'OK' else 'ÉCHEC' end, coalesce(v_list, 'Aucun.');
  select string_agg(c.relname, ', ') into v_list
  from pg_catalog.pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
    and pg_catalog.has_table_privilege('authenticated', c.oid, 'TRUNCATE');
  return query select 'Sécurité', 'TRUNCATE refusé à authenticated',
    case when v_list is null then 'OK' else 'ÉCHEC' end, coalesce(v_list, 'Refusé partout.');
  select string_agg(c.relname, ', ') into v_list
  from pg_catalog.pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
    and c.relname in ('products', 'product_variants', 'sales', 'sale_items', 'stock_balances',
                      'stock_movements', 'payments', 'orders', 'order_items', 'expenses',
                      'purchases', 'inventory_sessions', 'sync_receipts', 'audit_logs')
    and pg_catalog.has_table_privilege('authenticated', c.oid, 'INSERT, UPDATE, DELETE');
  return query select 'Sécurité', 'Écritures métier réservées à la RPC',
    case when v_list is null then 'OK' else 'ÉCHEC' end,
    coalesce('Écriture directe possible : ' || v_list, 'Oui.');

  -- 5. Stockage des photos.
  return query select 'Stockage', 'Bucket business-files privé',
    case when exists (select 1 from storage.buckets where id = 'business-files' and not public)
      then 'OK' else 'ÉCHEC' end,
    coalesce((select format('public=%s, taille max=%s, types=%s', public, file_size_limit, allowed_mime_types)
              from storage.buckets where id = 'business-files'), 'Bucket absent');
  select string_agg(po.polname, ', ' order by po.polname) into v_list
  from pg_catalog.pg_policy po where po.polrelid = 'storage.objects'::regclass
    and po.polname like 'business_files_%';
  return query select 'Stockage', 'Politiques par propriétaire (4)',
    case when (select count(*) from pg_catalog.pg_policy po
               where po.polrelid = 'storage.objects'::regclass and po.polname like 'business_files_%') = 4
      then 'OK' else 'ÉCHEC' end, coalesce(v_list, 'Aucune');

  -- 6. PowerSync (informatif : non activé tant que les scripts ne sont pas exécutés).
  return query select 'PowerSync', 'Publication powersync', 'INFO',
    case when exists (select 1 from pg_catalog.pg_publication where pubname = 'powersync')
      then 'présente' else 'absente (normal avant activation)' end;
end;
$$;

select * from pg_temp.audit_shop();
