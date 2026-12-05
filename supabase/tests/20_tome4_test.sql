-- Tome 4 : historique des commandes, avance conservée, photos, paiements.
-- S'exécute après 10_business_rules_test.sql (mêmes comptes et produits).

-- Historique d'une commande et avance conservée à l'annulation.
do $$
declare
  v_order uuid := gen_random_uuid();
  v_paid numeric;
  f record;
  r jsonb;
begin
  perform test.as_user(test.id('a'));
  perform test.op('order.upsert', 'order', v_order, jsonb_build_object(
    'customer_id', test.id('customer'), 'due_date', public.shop_today() + 1,
    'items', jsonb_build_array(
      jsonb_build_object('variant_id', test.id('shirt_m'), 'quantity', 1),
      jsonb_build_object('variant_id', test.id('shirt_l'), 'quantity', 2)),
    'advance', jsonb_build_object('amount', 4000, 'method', 'wave',
      'paid_at', '2026-11-21T09:00:00Z')));
  perform test.op('order.set_status', 'order', v_order, '{"status":"confirmed"}');
  perform test.op('order.set_status', 'order', v_order, '{"status":"ready"}');
  r := test.op('order.cancel', 'order', v_order,
    '{"reason":"Client parti","refund_amount":0,"cancelled_at":"2026-11-22T10:00:00Z"}');
  perform test.eq((r ->> 'refunded_amount')::numeric, 0::numeric, 'avance conservée');

  perform test.eq((select count(*) from public.v_order_events where order_id = v_order), 4::bigint,
    'quatre événements');
  perform test.eq((select status from public.v_order_events
    where order_id = v_order and action = 'order.status' order by created_at, status desc limit 1)
    is not null, true, 'statut tracé');
  perform test.eq((select actor_id from public.v_order_events
    where order_id = v_order and action = 'order.cancelled'), test.id('a'), 'auteur de l''annulation');

  -- L'avance reste dans l'historique et n'est pas une vente.
  select coalesce(sum(amount), 0) into v_paid from public.payments where order_id = v_order;
  perform test.eq(v_paid, 4000.00, 'paiement conservé');
  perform test.eq((select count(*) from public.sales where order_id = v_order), 0::bigint,
    'commande annulée sans vente');
  select * into f from public.financial_summary('2026-11-21', '2026-11-21');
  perform test.eq(f.revenue, 0::numeric, 'pas de CA');
  perform test.eq(f.cash_in, 4000.00, 'avance encaissée à sa date');
  perform test.as_admin();
end;
$$;

-- RLS : l'historique d'une commande de A est invisible pour B.
do $$
begin
  perform test.as_user(test.id('b'));
  perform test.eq((select count(*) from public.v_order_events), 0::bigint, 'B ne voit rien');
  perform test.as_admin();
  execute 'set role anon';
  perform test.expect_error('select count(*) from public.v_order_events', 'permission denied');
  execute 'reset role';
end;
$$;

-- Photo : chemin dans le dossier du propriétaire uniquement.
do $$
declare r jsonb;
begin
  perform test.as_user(test.id('a'));
  r := test.op('product.upsert', 'product', test.id('shirt'), jsonb_build_object(
    'image_path', test.id('a')::text || '/products/' || test.id('shirt')::text || '/p1.jpg'));
  perform test.eq(r ->> 'status', 'accepted', 'chemin valide');
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.upsert', 'product', %L,
    '{"image_path":"%s/products/x.jpg"}') $q$, test.id('shirt'), test.id('b')),
    'products_image_path_owner_check');
  perform test.eq((select image_path from public.products where id = test.id('shirt')),
    test.id('a')::text || '/products/' || test.id('shirt')::text || '/p1.jpg', 'photo inchangée');
  -- Désactivation d'une taille : conservée avec son historique.
  r := test.op('product.upsert', 'product', test.id('shirt'), jsonb_build_object(
    'variants', jsonb_build_array(jsonb_build_object('id', test.id('shirt_xl'), 'is_active', false,
      'label', 'XL (ancien)'))));
  perform test.eq((select is_active from public.product_variants where id = test.id('shirt_xl')), false,
    'taille désactivée');
  perform test.eq((select count(*) from public.product_variants where id = test.id('shirt_xl')), 1::bigint,
    'taille conservée');
  perform test.as_admin();
end;
$$;

-- Paiement d'une vente : montant positif, plafonné au reste, daté réellement.
do $$
declare
  v_sale uuid := gen_random_uuid();
  v_pay uuid := gen_random_uuid();
  v_op uuid := gen_random_uuid();
  v_payload jsonb;
  f record;
begin
  perform test.as_user(test.id('a'));
  perform test.op('sale.post', 'sale', v_sale, jsonb_build_object('sale_date', '2026-10-20T09:00:00Z',
    'customer_id', test.id('customer'),
    'items', jsonb_build_array(jsonb_build_object('variant_id', test.id('shirt_m'), 'quantity', 1))));
  perform test.expect_error(pg_catalog.format($q$ select test.op('payment.record', 'payment', gen_random_uuid(),
    '{"document_type":"sale","document_id":"%s","amount":-5}') $q$, v_sale), 'payment_amount_invalid');
  perform test.expect_error(pg_catalog.format($q$ select test.op('payment.record', 'payment', gen_random_uuid(),
    '{"document_type":"sale","document_id":"%s","amount":999999}') $q$, v_sale), 'payment_exceeds_balance');
  v_payload := jsonb_build_object('document_type', 'sale', 'document_id', v_sale, 'amount', 3000,
    'method', 'cash', 'paid_at', '2026-10-22T12:00:00Z', 'reference', 'Reçu 12');
  perform test.op('payment.record', 'payment', v_pay, v_payload, v_op);
  perform test.op('payment.record', 'payment', v_pay, v_payload, v_op);
  perform test.eq((select count(*) from public.payments where id = v_pay), 1::bigint, 'pas de doublon');
  perform test.eq((select reference from public.payments where id = v_pay), 'Reçu 12', 'référence');
  perform test.eq((select balance_due from public.sales where id = v_sale), 5000.00, 'solde mis à jour');
  perform test.eq((select sale_date from public.sales where id = v_sale), '2026-10-20T09:00:00Z'::timestamptz,
    'date de vente inchangée');
  -- Dates fixes passées : une vente datée « maintenant » ailleurs dans les
  -- tests ne peut pas tomber ce jour-là, quel que soit le jour d'exécution.
  select * into f from public.financial_summary('2026-10-22', '2026-10-22');
  perform test.eq(f.revenue, 0::numeric, 'paiement sans CA rétroactif');
  perform test.eq(f.cash_in, 3000.00, 'encaissé à la date réelle');
  perform test.as_admin();
end;
$$;

select 'tome 4: OK' as result;
