-- Tome 7 — isolation stricte entre commerçants (A et B).
-- Tentatives d'accès croisé à TOUS les niveaux : tables, relations, RPC,
-- usurpation du propriétaire, vues, synthèses financières, Storage.
-- S'exécute après les tests précédents : A et B possèdent déjà des produits,
-- ventes, commandes, paiements, clients et dépenses distincts.

create function test.expect_refused(p_sql text, p_label text)
returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    raise notice 'REFUS [%] : %', p_label, sqlerrm;
    return;
  end;
  raise exception 'ÉCHEC % : accès accepté alors qu''il devait être refusé', p_label;
end;
$$;
grant execute on function test.expect_refused(text, text) to authenticated, anon;

-- Ressources de A, relevées par l'administrateur (hors RLS).
create table test.a_refs as
select
  (select id from public.products where owner_id = test.id('a') and is_active order by created_at limit 1) as product,
  (select id from public.product_variants where owner_id = test.id('a') order by created_at limit 1) as variant,
  (select id from public.sales where owner_id = test.id('a') and status <> 'cancelled' order by created_at limit 1) as sale,
  (select id from public.orders where owner_id = test.id('a') and status in ('pending', 'confirmed', 'ready') order by created_at limit 1) as ord,
  (select id from public.customers where owner_id = test.id('a') limit 1) as customer,
  (select id from public.expenses where owner_id = test.id('a') and cancelled_at is null limit 1) as expense,
  (select id from public.payments where owner_id = test.id('a') limit 1) as payment;
grant select on test.a_refs to authenticated;

-- Photo de A dans son dossier privé.
insert into storage.objects(bucket_id, name, owner)
values ('business-files', test.id('a')::text || '/products/' ||
  test.id('shirt')::text || '/photo-a.jpg', test.id('a'));

-- 0. Contrôle préalable : A possède bien des données de chaque nature.
do $$
declare r test.a_refs;
begin
  select * into r from test.a_refs;
  perform test.eq(r.product is not null and r.variant is not null and r.sale is not null
    and r.ord is not null and r.customer is not null and r.expense is not null
    and r.payment is not null, true, 'données de A présentes');
end;
$$;

-- 1. LECTURE : B ne voit AUCUNE ligne de A, dans aucune table ni vue.
do $$
declare
  v_rel record;
  v_count bigint;
  v_owner_col text;
begin
  perform test.as_user(test.id('b'));
  for v_rel in
    select c.relname, c.relkind from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'v')
      and exists (select 1 from pg_attribute a where a.attrelid = c.oid
                  and a.attname in ('owner_id', 'id') and not a.attisdropped)
  loop
    v_owner_col := case when v_rel.relname = 'profiles' then 'id' else 'owner_id' end;
    if not exists (select 1 from pg_attribute a join pg_class c on c.oid = a.attrelid
                   join pg_namespace n on n.oid = c.relnamespace
                   where n.nspname = 'public' and c.relname = v_rel.relname
                     and a.attname = v_owner_col) then
      continue;
    end if;
    begin
      execute pg_catalog.format('select count(*) from public.%I where %I = %L',
        v_rel.relname, v_owner_col, test.id('a')) into v_count;
    exception when insufficient_privilege then
      v_count := 0; -- table non lisible du tout : accès refusé.
    end;
    perform test.eq(v_count, 0::bigint, 'B lit ' || v_rel.relname || ' de A');
  end loop;
  -- Accès direct par identifiant.
  perform test.eq((select count(*) from public.products where id = (select product from test.a_refs)),
    0::bigint, 'B lit le produit de A par son id');
  perform test.eq((select count(*) from public.sales where id = (select sale from test.a_refs)),
    0::bigint, 'B lit la vente de A par son id');
  perform test.eq((select count(*) from public.v_product_stock where product_id = (select product from test.a_refs)),
    0::bigint, 'B lit le stock de A par la vue');
  perform test.as_admin();
end;
$$;

-- 1 bis. A voit ses données, et seulement les siennes.
do $$
begin
  perform test.as_user(test.id('a'));
  perform test.eq((select count(*) > 0 from public.products), true, 'A voit ses produits');
  perform test.eq((select count(*) from public.products where owner_id <> test.id('a')), 0::bigint,
    'A ne voit que ses produits');
  perform test.eq((select count(*) from public.sales where owner_id <> test.id('a')), 0::bigint,
    'A ne voit que ses ventes');
  perform test.as_admin();
end;
$$;

-- 2. ÉCRITURE DIRECTE (hors RPC) : modification, suppression, insertion.
do $$
declare
  v_rel record;
  v_rows bigint;
  r test.a_refs;
  v_before text;
begin
  select * into r from test.a_refs;
  v_before := (select name from public.customers where id = r.customer);
  perform test.as_user(test.id('b'));
  -- Tables modifiables par le client : la RLS rend les lignes de A invisibles.
  update public.customers set name = 'Piraté' where id = r.customer;
  get diagnostics v_rows = row_count;
  perform test.eq(v_rows, 0::bigint, 'B modifie le client de A');
  update public.business_settings set business_name = 'Piraté' where owner_id = test.id('a');
  get diagnostics v_rows = row_count;
  perform test.eq(v_rows, 0::bigint, 'B modifie les paramètres de A');
  -- Tables protégées : aucune écriture directe (RPC uniquement).
  perform test.expect_refused(pg_catalog.format(
    'update public.products set name = %L where id = %L', 'Piraté', r.product), 'B modifie le produit de A');
  perform test.expect_refused(pg_catalog.format(
    'update public.orders set status = %L where id = %L', 'cancelled', r.ord), 'B modifie la commande de A');
  -- Suppression : refusée sur toutes les tables, quel que soit le propriétaire.
  for v_rel in
    select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r'
  loop
    perform test.expect_refused(pg_catalog.format('delete from public.%I', v_rel.relname),
      'B supprime dans ' || v_rel.relname);
  end loop;
  -- Insertion dans l'espace de A : refusée (with check owner_id = auth.uid()).
  perform test.expect_refused(pg_catalog.format(
    'insert into public.customers(owner_id, name) values (%L, %L)', test.id('a'), 'Intrus'),
    'B crée un client chez A');
  perform test.expect_refused(pg_catalog.format(
    'insert into public.product_categories(owner_id, name) values (%L, %L)', test.id('a'), 'Intrus'),
    'B crée une catégorie chez A');
  -- Changement de propriétaire de SA propre ligne vers A : refusé.
  perform test.expect_refused(pg_catalog.format(
    'update public.customers set owner_id = %L where owner_id = %L', test.id('a'), test.id('b')),
    'B transfère son client à A');
  perform test.as_admin();
  perform test.eq((select name from public.customers where id = r.customer), v_before, 'client de A intact');
  perform test.eq((select count(*) from public.customers where owner_id = test.id('a') and name = 'Intrus'),
    0::bigint, 'aucun intrus chez A');
end;
$$;

-- 3. RELATIONS et RPC : B ne peut utiliser aucune ressource de A.
do $$
declare
  r test.a_refs;
  v_stock numeric;
  v_sale_status text;
  v_order_status text;
  v_paid numeric;
begin
  select * into r from test.a_refs;
  v_stock := (select sum(quantity) from public.stock_balances where owner_id = test.id('a'));
  v_sale_status := (select status from public.sales where id = r.sale);
  v_order_status := (select status from public.orders where id = r.ord);
  v_paid := (select paid_amount from public.sales where id = r.sale);
  perform test.as_user(test.id('b'));

  -- Vente de B sur une taille de A.
  perform test.expect_refused(pg_catalog.format($q$ select test.op('sale.post', 'sale', gen_random_uuid(),
    jsonb_build_object('items', jsonb_build_array(jsonb_build_object('variant_id', %L, 'quantity', 1)),
      'payments', jsonb_build_array(jsonb_build_object('amount', 1000)))) $q$, r.variant),
    'vente de B sur un produit de A');
  -- Vente de B pour un client de A.
  perform test.expect_refused(pg_catalog.format($q$ select test.op('sale.post', 'sale', gen_random_uuid(),
    jsonb_build_object('customer_id', %L, 'items', jsonb_build_array(jsonb_build_object(
      'product_id', (select id from public.products where owner_id = %L limit 1), 'quantity', 1)))) $q$,
    r.customer, test.id('b')), 'vente de B pour un client de A');
  -- Paiement de B sur une vente de A.
  perform test.expect_refused(pg_catalog.format($q$ select test.op('payment.record', 'payment', gen_random_uuid(),
    jsonb_build_object('document_type', 'sale', 'document_id', %L, 'amount', 100)) $q$, r.sale),
    'paiement de B sur une vente de A');
  -- Mouvements de stock, entrée, pointage sur une taille de A.
  perform test.expect_refused(pg_catalog.format($q$ select test.op('stock.adjust', 'product_variant', %L,
    '{"movement_type":"loss","quantity":1}') $q$, r.variant), 'perte de B sur une taille de A');
  perform test.expect_refused(pg_catalog.format($q$ select test.op('stock.entry', 'purchase', gen_random_uuid(),
    jsonb_build_object('items', jsonb_build_array(jsonb_build_object('variant_id', %L, 'quantity', 5,
      'unit_cost', 1)), 'paid_amount', 0)) $q$, r.variant), 'entrée de B sur une taille de A');
  perform test.expect_refused(pg_catalog.format($q$ select test.op('inventory.validate', 'inventory_session',
    gen_random_uuid(), jsonb_build_object('items', jsonb_build_array(jsonb_build_object(
      'variant_id', %L, 'counted_quantity', 0)), 'force', true)) $q$, r.variant), 'pointage de B chez A');
  -- Annulation de la vente / de la commande de A.
  perform test.expect_refused(pg_catalog.format($q$ select test.op('sale.cancel', 'sale', %L,
    '{"reason":"intrus"}') $q$, r.sale), 'B annule la vente de A');
  perform test.expect_refused(pg_catalog.format($q$ select test.op('order.cancel', 'order', %L,
    '{"reason":"intrus","refund_amount":0}') $q$, r.ord), 'B annule la commande de A');
  perform test.expect_refused(pg_catalog.format($q$ select test.op('order.set_status', 'order', %L,
    '{"status":"ready"}') $q$, r.ord), 'B change le statut de la commande de A');
  -- Commande de B avec un client de A.
  perform test.expect_refused(pg_catalog.format($q$ select test.op('order.upsert', 'order', gen_random_uuid(),
    jsonb_build_object('customer_id', %L, 'items', jsonb_build_array())) $q$, r.customer),
    'commande de B pour un client de A');
  -- Modification du produit / client / dépense de A par leur identifiant.
  perform test.expect_refused(pg_catalog.format($q$ select test.op('product.upsert', 'product', %L,
    '{"name":"Piraté"}') $q$, r.product), 'B modifie le produit de A par RPC');
  perform test.expect_refused(pg_catalog.format($q$ select test.op('customer.upsert', 'customer', %L,
    '{"name":"Piraté"}') $q$, r.customer), 'B modifie le client de A par RPC');
  perform test.expect_refused(pg_catalog.format($q$ select test.op('expense.cancel', 'expense', %L,
    '{"reason":"intrus"}') $q$, r.expense), 'B annule la dépense de A');
  perform test.as_admin();
end;
$$;

-- Données de A intactes après toutes ces tentatives.
do $$
declare r test.a_refs;
begin
  perform test.as_admin();
  select * into r from test.a_refs;
  perform test.eq((select name <> 'Piraté' from public.products where id = r.product), true, 'produit de A intact');
  perform test.eq((select status <> 'cancelled' from public.sales where id = r.sale), true, 'vente de A intacte');
  perform test.eq((select cancelled_at is null from public.expenses where id = r.expense), true, 'dépense de A intacte');
  perform test.eq((select status from public.orders where id = r.ord) in ('pending', 'confirmed', 'ready'),
    true, 'commande de A intacte');
  perform test.eq((select count(*) from public.stock_movements
    where owner_id = test.id('b') and variant_id = r.variant), 0::bigint, 'aucun mouvement de B sur A');
  perform test.eq((select count(*) from public.payments
    where owner_id = test.id('b') and sale_id = r.sale), 0::bigint, 'aucun paiement de B sur A');
end;
$$;

-- 4. USURPATION : un owner_id glissé dans le payload est ignoré.
do $$
declare
  v_product uuid := gen_random_uuid();
  v_expense uuid := gen_random_uuid();
begin
  perform test.as_user(test.id('b'));
  perform test.op('product.upsert', 'product', v_product,
    jsonb_build_object('name', 'Usurpation', 'owner_id', test.id('a')));
  perform test.op('expense.record', 'expense', v_expense,
    jsonb_build_object('label', 'Usurpation', 'amount', 10, 'owner_id', test.id('a'),
      'expense_date', '2026-11-20'));
  perform test.as_admin();
  perform test.eq((select owner_id from public.products where id = v_product), test.id('b'),
    'produit rattaché à B, pas à A');
  perform test.eq((select owner_id from public.expenses where id = v_expense), test.id('b'),
    'dépense rattachée à B, pas à A');
  perform test.eq((select count(*) from public.expenses where owner_id = test.id('a')
    and label = 'Usurpation'), 0::bigint, 'rien chez A');
end;
$$;

-- 5. RÉUTILISATION d'un identifiant d'opération de A : B n'obtient jamais
--    le reçu de A (les reçus sont rangés par propriétaire).
do $$
declare
  v_op uuid;
  v_resp jsonb;
begin
  v_op := (select operation_id from public.sync_receipts where owner_id = test.id('a')
    and operation_type = 'expense.record' limit 1);
  perform test.as_user(test.id('b'));
  v_resp := test.op('expense.record', 'expense', gen_random_uuid(),
    jsonb_build_object('label', 'Rejeu', 'amount', 1, 'expense_date', '2026-11-20'), v_op);
  perform test.eq(v_resp ->> 'entity_id' is distinct from
    (select entity_id::text from public.sync_receipts where owner_id = test.id('a') and operation_id = v_op),
    true, 'reçu de A non divulgué');
  perform test.eq((select count(*) from public.sync_receipts where owner_id = test.id('a')), 0::bigint,
    'reçus de A invisibles');
  perform test.as_admin();
end;
$$;

-- 6. FINANCES : les synthèses de B ignorent l'activité de A.
do $$
declare
  f_a record;
  f_b record;
begin
  perform test.as_user(test.id('a'));
  select * into f_a from public.financial_summary('2026-11-01', '2026-11-30');
  perform test.as_user(test.id('b'));
  select * into f_b from public.financial_summary('2026-11-01', '2026-11-30');
  perform test.eq(f_a.revenue > 0, true, 'A a un chiffre d''affaires');
  perform test.eq(f_b.revenue < f_a.revenue, true, 'B ne voit pas le CA de A');
  perform test.eq((select count(*) from public.daily_financials('2026-11-01', '2026-11-30')
    where revenue >= f_a.revenue and f_a.revenue > f_b.revenue), 0::bigint, 'journalier de B sans A');
  perform test.as_admin();
end;
$$;

-- 7. STORAGE : B ne peut ni lire, ni remplacer, ni supprimer la photo de A,
--    ni écrire dans le dossier de A.
do $$
declare
  v_rows bigint;
  v_name text := test.id('a')::text || '/products/' || test.id('shirt')::text || '/photo-a.jpg';
begin
  perform test.as_user(test.id('b'));
  perform test.eq((select count(*) from storage.objects where name = v_name), 0::bigint,
    'B lit la photo de A');
  delete from storage.objects where name = v_name;
  get diagnostics v_rows = row_count;
  perform test.eq(v_rows, 0::bigint, 'B supprime la photo de A');
  update storage.objects set name = test.id('b')::text || '/vol.jpg' where name = v_name;
  get diagnostics v_rows = row_count;
  perform test.eq(v_rows, 0::bigint, 'B déplace la photo de A');
  perform test.expect_refused(pg_catalog.format(
    'insert into storage.objects(bucket_id, name) values (%L, %L)', 'business-files',
    test.id('a')::text || '/products/x/intrus.jpg'), 'B écrit dans le dossier de A');
  -- NB : un nom « B/../A/x » est une clé littérale rangée chez B (premier
  -- segment = B) : il ne donne aucun accès aux fichiers de A.
  -- Référence en base vers la photo de A : refusée par la contrainte.
  perform test.expect_refused(pg_catalog.format($q$ select test.op('product.upsert', 'product',
    (select id from public.products where owner_id = %L limit 1), jsonb_build_object('image_path', %L)) $q$,
    test.id('b'), v_name), 'B référence la photo de A');
  perform test.as_user(test.id('a'));
  perform test.eq((select count(*) from storage.objects where name = v_name), 1::bigint,
    'A lit sa photo');
  perform test.as_admin();
  perform test.eq((select count(*) from storage.objects where name = v_name), 1::bigint,
    'photo de A intacte');
end;
$$;

-- 8. ANONYME : aucun accès, ni lecture ni RPC.
do $$
begin
  execute 'set role anon';
  perform test.expect_refused('select count(*) from public.products', 'anon lit les produits');
  perform test.expect_refused('select count(*) from public.v_product_stock', 'anon lit la vue');
  perform test.expect_refused($q$ select public.financial_summary('2026-11-01', '2026-11-30') $q$,
    'anon lit les finances');
  execute 'reset role';
end;
$$;

select 'isolation A/B : OK' as result;
