-- Sync Streams exécutés comme PowerSync : chaque requête du YAML est jouée
-- sous powersync_role (BYPASSRLS) pour un compte, puis comparée à ce que ce
-- compte voit avec la RLS. Données : comptes A (tests 10/20) et B (ci-dessous).

\ir ../powersync/01_role.sql
\ir ../powersync/02_publication.sql
grant usage on schema test to powersync_role;
grant execute on all functions in schema test to powersync_role;
\i :streams_file

-- Données du compte B, avec lignes enfants, paiements et historique.
do $$
declare v_order uuid := gen_random_uuid();
begin
  perform test.as_user(test.id('b'));
  perform test.op('product.upsert', 'product', '30000000-0000-0000-0000-000000000001', jsonb_build_object(
    'name', 'Pagne', 'purchase_price', 3000, 'selling_price', 6000,
    'variants', jsonb_build_array(
      jsonb_build_object('id', '31000000-0000-0000-0000-000000000001', 'label', '2 m'),
      jsonb_build_object('id', '31000000-0000-0000-0000-000000000002', 'label', '6 m'))));
  perform test.op('stock.adjust', 'product_variant', '31000000-0000-0000-0000-000000000001',
    '{"movement_type":"opening_balance","quantity":10,"unit_cost":3000}');
  perform test.op('customer.upsert', 'customer', '32000000-0000-0000-0000-000000000001', '{"name":"Cliente B"}');
  perform test.op('sale.post', 'sale', gen_random_uuid(), jsonb_build_object(
    'customer_id', '32000000-0000-0000-0000-000000000001',
    'items', jsonb_build_array(jsonb_build_object('variant_id', '31000000-0000-0000-0000-000000000001', 'quantity', 2)),
    'payments', jsonb_build_array(jsonb_build_object('amount', 5000))));
  perform test.op('order.upsert', 'order', v_order, jsonb_build_object(
    'customer_id', '32000000-0000-0000-0000-000000000001',
    'items', jsonb_build_array(jsonb_build_object('variant_id', '31000000-0000-0000-0000-000000000002', 'quantity', 1)),
    'advance', jsonb_build_object('amount', 1000)));
  perform test.op('order.set_status', 'order', v_order, '{"status":"ready"}');
  perform test.op('expense.record', 'expense', gen_random_uuid(), '{"label":"Sac","amount":500}');
  perform test.as_admin();
end;
$$;

-- Isolation et complétude, pour chaque requête et chaque compte.
do $$
declare
  v_query record;
  v_user uuid;
  v_key text;
  v_sql text;
  v_mirror bigint;
  v_foreign bigint;
  v_rls bigint;
  v_checked int := 0;
begin
  foreach v_user in array array[test.id('a'), test.id('b')] loop
    for v_query in select * from test.stream_queries loop
      v_key := case when v_query.query like '%FROM profiles %' then 'id' else 'owner_id' end;
      -- Ce que PowerSync enverrait à la tablette de ce compte.
      v_sql := replace(v_query.query, 'auth.user_id()', quote_literal(v_user));
      execute 'set role powersync_role';
      execute format('select count(*), count(*) filter (where s.%I::text <> %L) from (%s) s',
        v_key, v_user, v_sql) into v_mirror, v_foreign;
      execute 'reset role';
      perform test.eq(v_foreign, 0::bigint, format('aucune ligne étrangère (%s)', v_query.query));
      -- Ce que ce compte voit lui-même avec la RLS.
      perform test.as_user(v_user);
      execute format('select count(*) from (%s) s', replace(v_query.query, 'auth.user_id()', 'auth.uid()'))
        into v_rls;
      perform test.as_admin();
      perform test.eq(v_mirror, v_rls, format('complet (%s)', v_query.query));
      v_checked := v_checked + 1;
    end loop;
  end loop;
  perform test.eq(v_checked, 46, '23 requêtes × 2 comptes');
end;
$$;

-- Requêtes non vides pour les deux comptes (le test n'est pas vacant).
do $$
declare
  v_user uuid;
  v_table text;
  v_count bigint;
begin
  foreach v_user in array array[test.id('a'), test.id('b')] loop
    foreach v_table in array array['business_settings', 'products', 'product_variants',
      'stock_balances', 'stock_movements', 'customers', 'sales', 'sale_items', 'payments',
      'orders', 'order_items', 'expenses', 'audit_logs'] loop
      execute 'set role powersync_role';
      execute format('select count(*) from (%s) s',
        replace((select query from test.stream_queries where query like '%FROM ' || v_table || ' %'),
          'auth.user_id()', quote_literal(v_user))) into v_count;
      execute 'reset role';
      perform test.eq(v_count > 0, true, format('%s non vide pour %s', v_table, v_user));
    end loop;
  end loop;
end;
$$;

-- Lignes enfants : chaque enfant reçu a son parent dans le même miroir.
do $$
declare
  v_user uuid;
  v_pair text[];
  v_orphans bigint;
  v_child text;
  v_parent text;
begin
  foreach v_user in array array[test.id('a'), test.id('b')] loop
    foreach v_pair slice 1 in array array[
      ['sale_items', 'sale_id', 'sales'],
      ['sale_return_items', 'sale_return_id', 'sale_returns'],
      ['order_items', 'order_id', 'orders'],
      ['product_variants', 'product_id', 'products'],
      ['stock_balances', 'variant_id', 'product_variants'],
      ['stock_movements', 'variant_id', 'product_variants'],
      ['purchase_items', 'purchase_id', 'purchases'],
      ['inventory_items', 'session_id', 'inventory_sessions'],
      ['expenses', 'category_id', 'expense_categories'],
      ['payments', 'sale_id', 'sales'],
      ['payments', 'order_id', 'orders'],
      ['orders', 'customer_id', 'customers'],
      ['audit_logs', 'order_id', 'orders']] loop
      select replace(query, 'auth.user_id()', quote_literal(v_user)) into v_child
      from test.stream_queries where query like '%FROM ' || v_pair[1] || ' %';
      select replace(query, 'auth.user_id()', quote_literal(v_user)) into v_parent
      from test.stream_queries where query like '%FROM ' || v_pair[3] || ' %';
      execute 'set role powersync_role';
      execute format('select count(*) from (%s) c where c.%I is not null and c.%I not in (select p.id from (%s) p)',
        v_child, v_pair[2], v_pair[2], v_parent) into v_orphans;
      execute 'reset role';
      perform test.eq(v_orphans, 0::bigint, format('%s.%s → %s', v_pair[1], v_pair[2], v_pair[3]));
    end loop;
  end loop;
end;
$$;

-- Historique des commandes : projections JSON exploitables par l'application.
do $$
declare
  v_sql text;
  v_bad bigint;
  v_status bigint;
begin
  select replace(query, 'auth.user_id()', quote_literal(test.id('b'))) into v_sql
  from test.stream_queries where stream = 'order_events';
  execute 'set role powersync_role';
  execute format($f$select
      count(*) filter (where action not like 'order.%%' or order_id is null or created_at is null),
      count(*) filter (where action = 'order.status' and status = 'ready')
    from (%s) e$f$, v_sql) into v_bad, v_status;
  -- refund_amount / total_amount sont du texte JSON : numériques ou absents.
  execute format('select count(*) from (%s) e where (refund_amount is not null and refund_amount !~ ''^-?[0-9.]+$'')'
    || ' or (total_amount is not null and total_amount !~ ''^-?[0-9.]+$'')', v_sql) into v_bad;
  execute 'reset role';
  perform test.eq(v_bad, 0::bigint, 'montants exploitables');
  perform test.eq(v_status, 1::bigint, 'changement de statut transmis');
end;
$$;

-- Mises à jour et suppressions sur les tables sans `id` comme clé primaire :
-- contenu réel du journal logique (extension test_decoding). Le décodage ne
-- voit que les transactions validées : chaque modification est une
-- instruction autonome, lue ensuite.
select pg_create_logical_replication_slot('powersync_test_decoding', 'test_decoding');
insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-0000000000c1', 'c1@test.local'),
  ('00000000-0000-0000-0000-0000000000c2', 'c2@test.local');
create table test.decoded(step text, data text);
create table test.ids_before as
  select 'settings_c1' as name, id from public.business_settings
  where owner_id = '00000000-0000-0000-0000-0000000000c1'
  union all
  select 'settings_c2', id from public.business_settings
  where owner_id = '00000000-0000-0000-0000-0000000000c2'
  union all
  select 'balance_b', id from public.stock_balances
  where variant_id = '31000000-0000-0000-0000-000000000001';
select count(*) from pg_logical_slot_get_changes('powersync_test_decoding', null, null);

-- Identité FULL (posée par 02_publication.sql).
delete from public.business_settings where owner_id = '00000000-0000-0000-0000-0000000000c1';
update public.stock_balances set quantity = quantity
  where variant_id = '31000000-0000-0000-0000-000000000001';
insert into test.decoded select 'full', data
  from pg_logical_slot_get_changes('powersync_test_decoding', null, null);

-- Identité par défaut (situation d'avant 02_publication.sql).
insert into test.ids_before
  select 'balance_b2', id from public.stock_balances
  where variant_id = '31000000-0000-0000-0000-000000000002';
alter table public.business_settings replica identity default;
alter table public.stock_balances replica identity default;
delete from public.business_settings where owner_id = '00000000-0000-0000-0000-0000000000c2';
delete from public.stock_balances where variant_id = '31000000-0000-0000-0000-000000000002';
insert into test.decoded select 'default', data
  from pg_logical_slot_get_changes('powersync_test_decoding', null, null);
alter table public.business_settings replica identity full;
alter table public.stock_balances replica identity full;
select pg_drop_replication_slot('powersync_test_decoding');

do $$
declare
  v_settings_c1 text := (select id::text from test.ids_before where name = 'settings_c1');
  v_settings_c2 text := (select id::text from test.ids_before where name = 'settings_c2');
  v_balance text := (select id::text from test.ids_before where name = 'balance_b');
  v_delete text;
  v_update text;
begin
  select data into v_delete from test.decoded
  where step = 'full' and data like 'table public.business_settings: DELETE:%';
  perform test.eq(position(format('id[uuid]:''%s''', v_settings_c1) in v_delete) > 0, true,
    'FULL : la suppression transmet id');

  select data into v_update from test.decoded
  where step = 'full' and data like 'table public.stock_balances: UPDATE:%';
  perform test.eq(position('old-key:' in v_update) > 0, true, 'FULL : ancienne ligne transmise');
  perform test.eq(
    (length(v_update) - length(replace(v_update, format('id[uuid]:''%s''', v_balance), '')))
      / length(format('id[uuid]:''%s''', v_balance)),
    2, 'même id avant et après la mise à jour');

  select data into v_delete from test.decoded
  where step = 'default' and data like 'table public.business_settings: DELETE:%';
  perform test.eq(position('owner_id[uuid]' in v_delete) > 0, true, 'DEFAULT : clé métier seule');
  perform test.eq(position(v_settings_c2 in v_delete) = 0, true, 'DEFAULT : id absent de la suppression');

  -- stock_balances : clé composite (owner_id, location_id, variant_id) seule.
  select data into v_delete from test.decoded
  where step = 'default' and data like 'table public.stock_balances: DELETE:%';
  perform test.eq(position('variant_id[uuid]' in v_delete) > 0, true, 'DEFAULT : clé composite seule');
  perform test.eq(
    position((select id::text from test.ids_before where name = 'balance_b2') in v_delete) = 0,
    true, 'DEFAULT : id du solde absent');

  -- Aucune fonction ne modifie la colonne id d'une ligne existante.
  perform test.eq((select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and p.prosrc ~* 'update[^;]*\mset\s+id\s*='), 0::bigint, 'id immuable');
end;
$$;

-- Nettoyage : retour arrière complet.
revoke execute on all functions in schema test from powersync_role;
revoke usage on schema test from powersync_role;
revoke select on test.stream_queries from powersync_role;
\ir ../powersync/99_rollback.sql

select 'powersync streams: OK' as result;
