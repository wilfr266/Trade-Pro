-- Tests métier exécutés sur une base locale JETABLE (voir run_local.sh).
-- Chaque bloc échoue avec une exception explicite si une règle est violée.

create schema test;
grant usage on schema test to authenticated, anon;

create function test.eq(p_actual anyelement, p_expected anyelement, p_label text)
returns void language plpgsql as $$
begin
  if p_actual is distinct from p_expected then
    raise exception 'ÉCHEC % : obtenu %, attendu %', p_label, p_actual, p_expected;
  end if;
end;
$$;

create function test.as_user(p_user uuid)
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_user::text, false);
  execute 'set role authenticated';
end;
$$;

create function test.as_admin()
returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claim.sub', '', false);
end;
$$;

-- Appel de la RPC exactement comme le client Flutter.
create function test.op(p_type text, p_entity_type text, p_entity_id uuid, p_payload jsonb,
  p_operation_id uuid default gen_random_uuid(), p_base text default null)
returns jsonb language sql as $$
  select public.apply_sync_operation(p_operation_id, p_entity_type, p_entity_id, p_type,
    p_payload, p_base, '2026-11-19T10:00:00Z'::timestamptz)
$$;

-- Attend une erreur dont le message contient p_code.
create function test.expect_error(p_sql text, p_code text)
returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if position(p_code in sqlerrm) = 0 then
      raise exception 'ÉCHEC attendu %, obtenu %', p_code, sqlerrm;
    end if;
    return;
  end;
  raise exception 'ÉCHEC : aucune erreur, % attendu', p_code;
end;
$$;

grant execute on all functions in schema test to authenticated, anon;

-- Deux propriétaires distincts.
insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-00000000000a', 'a@test.local'),
  ('00000000-0000-0000-0000-00000000000b', 'b@test.local');

-- Identifiants fixes lisibles.
create table test.ids(name text primary key, id uuid not null);
insert into test.ids values
  ('a', '00000000-0000-0000-0000-00000000000a'),
  ('b', '00000000-0000-0000-0000-00000000000b'),
  ('shirt', '10000000-0000-0000-0000-000000000001'),
  ('shirt_s', '11000000-0000-0000-0000-000000000001'),
  ('shirt_m', '11000000-0000-0000-0000-000000000002'),
  ('shirt_l', '11000000-0000-0000-0000-000000000003'),
  ('shirt_xl', '11000000-0000-0000-0000-000000000004'),
  ('bag', '10000000-0000-0000-0000-000000000002'),
  ('bag_std', '11000000-0000-0000-0000-000000000010'),
  ('customer', '20000000-0000-0000-0000-000000000001');
grant select on test.ids to authenticated;

create function test.id(p_name text) returns uuid language sql stable as $$
  select id from test.ids where name = p_name
$$;

-- Fuseau UTC pour des dates déterministes (Africa/Abidjan est aussi UTC+0).
update public.business_settings set timezone = 'Africa/Abidjan';

-- 1 & 2. Création d'un produit avec tailles ; produit simple avec variante par défaut.
do $$
declare r jsonb;
begin
  perform test.as_user(test.id('a'));
  r := test.op('product.upsert', 'product', test.id('shirt'), jsonb_build_object(
    'name', 'Chemise homme', 'sku', 'CH-001', 'purchase_price', 5000, 'selling_price', 8000,
    'minimum_stock', 6,
    'variants', jsonb_build_array(
      jsonb_build_object('id', test.id('shirt_s'), 'label', 'S'),
      jsonb_build_object('id', test.id('shirt_m'), 'label', 'M'),
      jsonb_build_object('id', test.id('shirt_l'), 'label', 'L'),
      jsonb_build_object('id', test.id('shirt_xl'), 'label', 'XL'))));
  perform test.eq(r ->> 'status', 'accepted', 'produit accepté');
  perform test.eq((select count(*) from public.product_variants where product_id = test.id('shirt')), 4::bigint, '4 tailles');
  perform test.eq((select count(*) from public.stock_balances where product_id = test.id('shirt')), 4::bigint, 'un solde par taille');

  r := test.op('product.upsert', 'product', test.id('bag'), jsonb_build_object(
    'name', 'Sac', 'purchase_price', 2000, 'selling_price', 3500, 'default_variant_id', test.id('bag_std')));
  perform test.eq((select label from public.product_variants where id = test.id('bag_std')), 'Standard', 'variante par défaut');
  perform test.as_admin();
end;
$$;

-- 3 & 9. Entrée de stock et coût moyen pondéré.
do $$
declare r jsonb;
begin
  perform test.as_user(test.id('a'));
  r := test.op('stock.entry', 'purchase', gen_random_uuid(), jsonb_build_object(
    'supplier_name', 'Grossiste Adjamé', 'paid_amount', 50000, 'payment_method', 'cash',
    'purchase_date', '2026-11-01T09:00:00Z',
    'items', jsonb_build_array(
      jsonb_build_object('variant_id', test.id('shirt_s'), 'quantity', 5, 'unit_cost', 5000),
      jsonb_build_object('variant_id', test.id('shirt_m'), 'quantity', 5, 'unit_cost', 5000))));
  perform test.eq(r ->> 'status', 'accepted', 'entrée acceptée');
  perform test.eq((select quantity from public.v_variant_stock where variant_id = test.id('shirt_m')), 5.000, 'stock M après entrée');

  -- 5 unités à 5 000 puis 5 unités à 6 000 → CMP = 5 500.
  r := test.op('stock.entry', 'purchase', gen_random_uuid(), jsonb_build_object(
    'purchase_date', '2026-11-01T10:00:00Z',
    'items', jsonb_build_array(jsonb_build_object('variant_id', test.id('shirt_m'), 'quantity', 5, 'unit_cost', 6000))));
  perform test.eq((select average_cost from public.stock_balances where variant_id = test.id('shirt_m')), 5500.00, 'CMP');
  perform test.eq((select stock_value_at_cost from public.v_variant_stock where variant_id = test.id('shirt_m')), 55000.00, 'valeur au CMP');
  perform test.eq((select potential_sales_value from public.v_variant_stock where variant_id = test.id('shirt_m')), 80000.00, 'valeur de vente potentielle');
  perform test.eq((select balance_due from public.purchases where paid_amount = 0 and total_amount = 30000), 30000.00, 'entrée non payée');
  perform test.as_admin();
end;
$$;

-- 4 & 5. Sortie (perte) et stock restant ; stock négatif interdit.
do $$
declare r jsonb;
begin
  perform test.as_user(test.id('a'));
  r := test.op('stock.adjust', 'product_variant', test.id('shirt_s'), jsonb_build_object(
    'movement_type', 'damage', 'quantity', 1, 'notes', 'Tache irrécupérable'));
  perform test.eq((r ->> 'quantity_after')::numeric, 4.000, 'stock S après casse');
  perform test.eq((select total_quantity from public.v_product_stock where product_id = test.id('shirt')), 14.000, 'stock total = somme des tailles');
  perform test.expect_error($q$ select test.op('stock.adjust', 'product_variant', test.id('shirt_xl'),
    '{"movement_type":"loss","quantity":1}') $q$, 'insufficient_stock');
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('shirt_xl')), 0.000, 'XL inchangé');
  perform test.eq((select count(*) from public.stock_movements where variant_id = test.id('shirt_xl')), 0::bigint, 'aucun mouvement en échec');
  perform test.as_admin();
end;
$$;

-- 6. Pointage : théorique vs compté, ajustement documenté, conflit si le stock a bougé.
do $$
declare r jsonb;
begin
  perform test.as_user(test.id('a'));
  r := test.op('inventory.validate', 'inventory_session', gen_random_uuid(), jsonb_build_object(
    'items', jsonb_build_array(
      jsonb_build_object('variant_id', test.id('shirt_s'), 'counted_quantity', 3, 'expected_quantity', 4))));
  perform test.eq(r ->> 'status', 'accepted', 'pointage accepté');
  perform test.eq((r -> 'lines' -> 0 ->> 'difference')::numeric, -1.000, 'écart de pointage');
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('shirt_s')), 3.000, 'stock S après pointage');
  perform test.eq((select movement_type from public.stock_movements where variant_id = test.id('shirt_s') and reference_type = 'inventory'),
    'negative_adjustment', 'ajustement tracé');

  r := test.op('inventory.validate', 'inventory_session', gen_random_uuid(), jsonb_build_object(
    'items', jsonb_build_array(
      jsonb_build_object('variant_id', test.id('shirt_s'), 'counted_quantity', 2, 'expected_quantity', 4))));
  perform test.eq(r ->> 'conflict_code', 'stock_changed_since_count', 'conflit de pointage');
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('shirt_s')), 3.000, 'conflit sans effet');
  perform test.as_admin();
end;
$$;

-- 7, 8, 10, 11, 12, 13. Exemple obligatoire : 5 articles achetés 5 000, vendus 8 000.
do $$
declare
  v_op uuid := gen_random_uuid();
  v_sale uuid := gen_random_uuid();
  v_payload jsonb;
  r jsonb;
  f record;
begin
  perform test.as_user(test.id('a'));
  -- Remet M à un CMP de 5 000 pour l'exemple : nouveau produit dédié.
  perform test.op('product.upsert', 'product', '10000000-0000-0000-0000-000000000099', jsonb_build_object(
    'name', 'Article exemple', 'purchase_price', 5000, 'selling_price', 8000,
    'default_variant_id', '11000000-0000-0000-0000-000000000099'));
  perform test.op('stock.adjust', 'product_variant', '11000000-0000-0000-0000-000000000099', jsonb_build_object(
    'movement_type', 'opening_balance', 'quantity', 10, 'unit_cost', 5000, 'occurred_at', '2026-11-01T08:00:00Z'));

  v_payload := jsonb_build_object('sale_date', '2026-11-10T11:00:00Z',
    'items', jsonb_build_array(jsonb_build_object('variant_id', '11000000-0000-0000-0000-000000000099', 'quantity', 5)),
    'payments', jsonb_build_array(jsonb_build_object('amount', 40000, 'method', 'cash')));
  r := test.op('sale.post', 'sale', v_sale, v_payload, v_op);
  perform test.eq((r ->> 'total_amount')::numeric, 40000.00, 'ventes 40 000');
  perform test.eq((r ->> 'cost_of_goods_sold')::numeric, 25000.00, 'coût 25 000');
  perform test.eq(r ->> 'sale_status', 'paid', 'vente payée');

  -- 8. Rejeu de la même opération : même reçu, aucun double mouvement.
  r := test.op('sale.post', 'sale', v_sale, v_payload, v_op);
  perform test.eq((select count(*) from public.stock_movements where reference_id = v_sale), 1::bigint, 'un seul mouvement');
  perform test.eq((select quantity from public.stock_balances where variant_id = '11000000-0000-0000-0000-000000000099'), 5.000, 'stock décrémenté une fois');
  -- Même UUID d'opération avec un autre contenu : refus.
  perform test.expect_error(pg_catalog.format($q$ select test.op('sale.post', 'sale', %L, '{"items":[]}', %L) $q$, v_sale, v_op),
    'idempotency_key_reused');
  -- Nouvelle opération sur la même vente : conflit, pas de doublon.
  r := test.op('sale.post', 'sale', v_sale, v_payload);
  perform test.eq(r ->> 'conflict_code', 'sale_already_exists', 'vente déjà existante');

  perform test.op('expense.record', 'expense', gen_random_uuid(), jsonb_build_object(
    'label', 'Taxi livraison', 'amount', 2000, 'expense_date', '2026-11-10',
    'category_id', (select id from public.expense_categories where name = 'Transport')));

  select * into f from public.financial_summary('2026-11-10', '2026-11-10');
  perform test.eq(f.revenue, 40000.00, 'CA du jour');
  perform test.eq(f.cost_of_goods_sold, 25000.00, 'coût du jour');
  perform test.eq(f.gross_profit, 15000.00, 'bénéfice brut 15 000');
  perform test.eq(f.expenses_total, 2000.00, 'dépenses 2 000');
  perform test.eq(f.net_profit, 13000.00, 'bénéfice net 13 000');
  perform test.eq(f.cash_in, 40000.00, 'encaissé');
  perform test.eq(f.net_cash_flow, 38000.00, 'trésorerie du jour');
  perform test.as_admin();
end;
$$;

-- 14, 15, 13. Vente à crédit, paiement partiel, CA ≠ encaissements, créance.
do $$
declare
  v_sale uuid := gen_random_uuid();
  r jsonb;
  f record;
begin
  perform test.as_user(test.id('a'));
  perform test.op('customer.upsert', 'customer', test.id('customer'), '{"name":"Awa Koné","phone":"+2250700000000"}');
  -- Crédit sans client : refusé.
  perform test.expect_error($q$ select test.op('sale.post', 'sale', gen_random_uuid(),
    '{"items":[{"variant_id":"11000000-0000-0000-0000-000000000099","quantity":1}]}') $q$,
    'customer_required_for_credit');

  r := test.op('sale.post', 'sale', v_sale, jsonb_build_object('sale_date', '2026-11-11T09:00:00Z',
    'customer_id', test.id('customer'), 'due_date', '2026-11-15',
    'items', jsonb_build_array(jsonb_build_object('variant_id', '11000000-0000-0000-0000-000000000099', 'quantity', 2)),
    'payments', jsonb_build_array(jsonb_build_object('amount', 5000, 'method', 'wave'))));
  perform test.eq(r ->> 'sale_status', 'partially_paid', 'vente partiellement payée');
  perform test.eq((r ->> 'balance_due')::numeric, 11000.00, 'reste à payer');

  select * into f from public.financial_summary('2026-11-11', '2026-11-11');
  perform test.eq(f.revenue, 16000.00, 'crédit compté dans le CA');
  perform test.eq(f.gross_profit, 6000.00, 'crédit compté dans le bénéfice');
  perform test.eq(f.cash_in, 5000.00, 'seule l''avance est encaissée');
  perform test.eq(f.unpaid_on_period_sales, 11000.00, 'créance de la période');

  -- Paiement partiel du client à une date ultérieure.
  r := test.op('customer.payment', 'customer', test.id('customer'), jsonb_build_object(
    'amount', 6000, 'method', 'cash', 'paid_at', '2026-11-20T10:00:00Z'));
  perform test.eq((select total_due from public.v_customer_balances where customer_id = test.id('customer')), 5000.00, 'solde client');
  perform test.expect_error(pg_catalog.format($q$ select test.op('customer.payment', 'customer', %L, '{"amount":999999}') $q$,
    test.id('customer')), 'payment_exceeds_customer_balance');
  select * into f from public.financial_summary('2026-11-20', '2026-11-20');
  perform test.eq(f.cash_in, 6000.00, 'encaissement daté du paiement');
  perform test.eq(f.revenue, 0::numeric, 'pas de CA le jour du paiement');
  perform test.as_admin();
end;
$$;

-- Annulation de vente : opérations compensatoires, historique conservé.
-- Vente refusée si le stock est insuffisant (stock du sac nul).
do $$
begin
  perform test.as_user(test.id('a'));
  perform test.expect_error(pg_catalog.format($q$ select test.op('sale.post', 'sale', gen_random_uuid(),
    '{"customer_id":"%s","items":[{"variant_id":"%s","quantity":1}]}') $q$,
    test.id('customer'), test.id('bag_std')), 'insufficient_stock');
  perform test.eq((select count(*) from public.sales where customer_id = test.id('customer')
    and sale_date::date = '2026-11-12'), 0::bigint, 'aucune vente partielle');
  perform test.as_admin();
end;
$$;

do $$
declare
  v_sale uuid := gen_random_uuid();
  r jsonb;
  f record;
begin
  perform test.as_user(test.id('a'));
  perform test.op('stock.adjust', 'product', test.id('bag'), '{"movement_type":"opening_balance","quantity":3,"unit_cost":2000,"occurred_at":"2026-11-01T08:00:00Z"}');
  perform test.op('sale.post', 'sale', v_sale, jsonb_build_object('sale_date', '2026-11-12T09:00:00Z',
    'items', jsonb_build_array(jsonb_build_object('variant_id', test.id('bag_std'), 'quantity', 2)),
    'payments', jsonb_build_array(jsonb_build_object('amount', 7000))));
  r := test.op('sale.cancel', 'sale', v_sale, '{"reason":"Erreur de saisie","cancelled_at":"2026-11-12T15:00:00Z"}');
  perform test.eq(r ->> 'status', 'accepted', 'annulation acceptée');
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('bag_std')), 3.000, 'stock réintégré');
  perform test.eq((select status from public.sales where id = v_sale), 'cancelled', 'vente conservée en annulée');
  perform test.eq((select count(*) from public.sale_items where sale_id = v_sale), 1::bigint, 'lignes conservées');
  select * into f from public.financial_summary('2026-11-12', '2026-11-12');
  perform test.eq(f.revenue, 0::numeric, 'vente annulée hors CA');
  perform test.eq(f.refunds_paid, 7000.00, 'remboursement en décaissement');
  r := test.op('sale.cancel', 'sale', v_sale, '{"reason":"bis"}');
  perform test.eq(r ->> 'conflict_code', 'sale_already_cancelled', 'double annulation refusée');
  perform test.as_admin();
end;
$$;

-- Retour client remis en stock : CA et coût diminués à la date du retour.
do $$
declare
  v_sale uuid := gen_random_uuid();
  v_item uuid := gen_random_uuid();
  r jsonb;
  f record;
begin
  perform test.as_user(test.id('a'));
  perform test.op('sale.post', 'sale', v_sale, jsonb_build_object('sale_date', '2026-11-13T09:00:00Z',
    'items', jsonb_build_array(jsonb_build_object('id', v_item, 'variant_id', test.id('bag_std'), 'quantity', 2)),
    'payments', jsonb_build_array(jsonb_build_object('amount', 7000))));
  r := test.op('sale.return', 'sale_return', gen_random_uuid(), jsonb_build_object('sale_id', v_sale,
    'restock', true, 'refund_amount', 3500, 'returned_at', '2026-11-13T16:00:00Z', 'items', jsonb_build_array(jsonb_build_object('sale_item_id', v_item, 'quantity', 1))));
  perform test.eq((r ->> 'return_amount')::numeric, 3500.00, 'montant retourné');
  select * into f from public.financial_summary('2026-11-13', '2026-11-13');
  perform test.eq(f.revenue, 3500.00, 'CA net du retour');
  perform test.eq(f.cost_of_goods_sold, 2000.00, 'coût net du retour');
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('bag_std')), 2.000, 'retour remis en stock');
  perform test.as_admin();
end;
$$;

-- 16 & 17. Dépense annulée exclue ; trésorerie mensuelle distincte du bénéfice.
do $$
declare
  v_expense uuid := gen_random_uuid();
  f record;
begin
  perform test.as_user(test.id('a'));
  perform test.op('expense.record', 'expense', v_expense, '{"label":"Loyer novembre","amount":50000,"expense_date":"2026-11-05"}');
  perform test.eq((select c.name from public.expenses e join public.expense_categories c on c.id = e.category_id where e.id = v_expense),
    'Autres', 'catégorie par défaut');
  perform test.op('expense.record', 'expense', gen_random_uuid(), '{"label":"Électricité","amount":10000,"expense_date":"2026-11-06"}');
  perform test.op('expense.cancel', 'expense', v_expense, '{"reason":"Doublon"}');
  perform test.eq((select status from public.expenses where id = v_expense), 'cancelled', 'dépense conservée');

  select * into f from public.financial_summary('2026-11-01', '2026-11-30');
  -- CA : 40 000 + 16 000 + (7 000 - 3 500) = 59 500.
  perform test.eq(f.revenue, 59500.00, 'CA du mois');
  -- Coût : 25 000 + 10 000 + (4 000 - 2 000) = 37 000.
  perform test.eq(f.cost_of_goods_sold, 37000.00, 'coût du mois');
  perform test.eq(f.gross_profit, 22500.00, 'bénéfice brut du mois');
  -- Dépenses : 2 000 + 10 000 (loyer annulé exclu).
  perform test.eq(f.expenses_total, 12000.00, 'dépenses du mois');
  perform test.eq(f.net_profit, 10500.00, 'bénéfice net du mois');
  -- Encaissé : 40 000 + 5 000 + 6 000 + 7 000 + 7 000 = 65 000 ; remboursé 10 500 ;
  -- entrées payées 50 000 ; dépenses 12 000.
  perform test.eq(f.cash_in, 65000.00, 'encaissements du mois');
  perform test.eq(f.refunds_paid, 10500.00, 'remboursements du mois');
  perform test.eq(f.purchases_paid, 50000.00, 'achats payés du mois');
  perform test.eq(f.net_cash_flow, -7500.00, 'trésorerie du mois');
  perform test.eq((select count(*) from public.daily_financials('2026-11-01', '2026-11-30')), 30::bigint, '30 jours');
  perform test.eq((select sum(net_profit) from public.daily_financials('2026-11-01', '2026-11-30')), 10500.00, 'cumul quotidien = mois');
  perform test.as_admin();
end;
$$;

-- 18. Commandes : classement, avance, livraison unique sans double sortie.
do $$
declare
  v_today date;
  v_late uuid := gen_random_uuid();
  v_now uuid := gen_random_uuid();
  v_later uuid := gen_random_uuid();
  v_sale uuid := gen_random_uuid();
  v_stock_before numeric;
  r jsonb;
begin
  perform test.as_user(test.id('a'));
  v_today := public.shop_today();
  v_stock_before := (select quantity from public.stock_balances where variant_id = test.id('shirt_m'));
  r := test.op('order.upsert', 'order', v_now, jsonb_build_object('customer_id', test.id('customer'),
    'due_date', v_today, 'items', jsonb_build_array(jsonb_build_object('variant_id', test.id('shirt_m'), 'quantity', 2)),
    'advance', jsonb_build_object('amount', 6000, 'method', 'orange_money')));
  perform test.eq((r ->> 'total_amount')::numeric, 16000.00, 'total commande');
  perform test.op('order.upsert', 'order', v_late, jsonb_build_object('customer_id', test.id('customer'),
    'due_date', v_today - 2, 'items', jsonb_build_array(jsonb_build_object('variant_id', test.id('shirt_m'), 'quantity', 1))));
  perform test.op('order.upsert', 'order', v_later, jsonb_build_object('customer_id', test.id('customer'),
    'due_date', v_today + 3, 'items', jsonb_build_array(jsonb_build_object('variant_id', test.id('shirt_m'), 'quantity', 1))));
  perform test.eq((select board_bucket from public.v_orders_board where id = v_now), 'today', 'aujourd''hui');
  perform test.eq((select board_bucket from public.v_orders_board where id = v_late), 'late', 'en retard');
  perform test.eq((select board_bucket from public.v_orders_board where id = v_later), 'upcoming', 'à venir');
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('shirt_m')), v_stock_before, 'commande sans sortie de stock');
  perform test.eq((select balance_due from public.orders where id = v_now), 10000.00, 'reste après avance');

  perform test.op('order.set_status', 'order', v_now, '{"status":"ready"}');
  r := test.op('order.deliver', 'order', v_now, jsonb_build_object('sale_id', v_sale,
    'payments', jsonb_build_array(jsonb_build_object('amount', 10000, 'method', 'cash'))));
  perform test.eq(r ->> 'status', 'accepted', 'livraison acceptée');
  perform test.eq((select board_bucket from public.v_orders_board where id = v_now), 'delivered', 'livrée');
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('shirt_m')), v_stock_before - 2, 'une sortie à la livraison');
  perform test.eq((select status from public.sales where id = v_sale), 'paid', 'avance + solde = vente payée');
  perform test.eq((select count(*) from public.payments where sale_id = v_sale), 2::bigint, 'avance rattachée à la vente');

  r := test.op('order.deliver', 'order', v_now, jsonb_build_object('sale_id', gen_random_uuid()));
  perform test.eq(r ->> 'conflict_code', 'order_already_delivered', 'double livraison refusée');
  perform test.eq((select count(*) from public.sales where order_id = v_now), 1::bigint, 'une seule vente par commande');
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('shirt_m')), v_stock_before - 2, 'pas de double sortie');

  r := test.op('order.cancel', 'order', v_late, '{"reason":"Client injoignable"}');
  perform test.eq((select board_bucket from public.v_orders_board where id = v_late), 'cancelled', 'annulée');
  perform test.as_admin();
end;
$$;

-- Créances en retard.
do $$
begin
  perform test.as_user(test.id('a'));
  perform test.eq((select bool_and(is_overdue) from public.v_receivables where customer_id = test.id('customer')), true, 'échéance dépassée');
  perform test.as_admin();
end;
$$;

-- 20. RLS : isolation entre propriétaires et droits d'écriture.
do $$
declare r jsonb;
begin
  perform test.as_user(test.id('b'));
  perform test.eq((select count(*) from public.products), 0::bigint, 'B ne voit pas les produits de A');
  perform test.eq((select count(*) from public.sales), 0::bigint, 'B ne voit pas les ventes de A');
  perform test.eq((select count(*) from public.v_variant_stock), 0::bigint, 'B ne voit pas le stock de A');
  perform test.eq((select revenue from public.financial_summary('2026-11-01', '2026-11-30')), 0::numeric, 'B : CA nul');
  perform test.expect_error(pg_catalog.format($q$ select test.op('sale.post', 'sale', gen_random_uuid(),
    '{"items":[{"variant_id":"%s","quantity":1}],"payments":[{"amount":8000}]}') $q$, test.id('shirt_m')), 'variant_unavailable');
  perform test.expect_error($q$ select test.op('product.upsert', 'product', '10000000-0000-0000-0000-000000000001', '{"name":"Vol"}') $q$, '');
  perform test.eq((select name from public.products where id = test.id('shirt')), null::text, 'invisible pour B');
  perform test.expect_error('truncate public.sales', 'permission denied');
  perform test.expect_error('insert into public.stock_movements(owner_id) values (auth.uid())', 'permission denied');
  perform test.expect_error('update public.stock_balances set quantity = 999', 'permission denied');
  perform test.expect_error('delete from public.sales', 'permission denied');
  perform test.expect_error($q$ select public.post_stock_movement(auth.uid(), gen_random_uuid(), 'sale', 1, null, 'x', null, 'k', null) $q$, 'permission denied');
  perform test.as_admin();

  perform test.as_user(test.id('a'));
  perform test.eq((select name from public.products where id = test.id('shirt')), 'Chemise homme', 'produit A intact');
  perform test.as_admin();

  execute 'set role anon';
  perform test.expect_error('select count(*) from public.products', 'permission denied');
  perform test.expect_error($q$ select public.apply_sync_operation(gen_random_uuid(), 'x', gen_random_uuid(), 'x', '{}', null, now()) $q$, 'permission denied');
  execute 'reset role';
end;
$$;

-- Le produit de B portant l'UUID de A n'a pas été créé.
do $$
begin
  perform test.eq((select count(*) from public.products where id = test.id('shirt')), 1::bigint, 'pas de collision inter-propriétaires');
end;
$$;

select 'business rules: OK' as result;
