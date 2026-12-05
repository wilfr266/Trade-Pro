-- Correction Tome 7 : création d'un produit avec son stock initial
-- (`product.create`, migration 20261124000100). S'exécute après les tests
-- précédents (mêmes comptes A et B).

insert into test.ids values
  ('p25', '60000000-0000-0000-0000-000000000001'),
  ('p25_std', '61000000-0000-0000-0000-000000000001'),
  ('p25_op', '62000000-0000-0000-0000-000000000001'),
  ('p0', '60000000-0000-0000-0000-000000000002'),
  ('p0_std', '61000000-0000-0000-0000-000000000002'),
  ('pneg', '60000000-0000-0000-0000-000000000003'),
  ('pneg_std', '61000000-0000-0000-0000-000000000003'),
  ('psz', '60000000-0000-0000-0000-000000000004'),
  ('psz_s', '61000000-0000-0000-0000-000000000041'),
  ('psz_m', '61000000-0000-0000-0000-000000000042'),
  ('psz_l', '61000000-0000-0000-0000-000000000043'),
  ('psz_xl', '61000000-0000-0000-0000-000000000044'),
  ('pbad', '60000000-0000-0000-0000-000000000005'),
  ('pbad_std', '61000000-0000-0000-0000-000000000005'),
  ('pb', '60000000-0000-0000-0000-000000000006'),
  ('pb_std', '61000000-0000-0000-0000-000000000006');

create function test.create_payload(p_name text, p_variants jsonb, p_stock jsonb)
returns jsonb language sql as $$
  select jsonb_build_object('name', p_name, 'purchase_price', 2000, 'selling_price', 3500,
    'variants', p_variants, 'initial_stock', p_stock,
    'occurred_at', '2026-11-24T08:00:00Z')
$$;
grant execute on function test.create_payload(text, jsonb, jsonb) to authenticated, anon;

create function test.std(p_variant text) returns jsonb language sql as $$
  select jsonb_build_array(jsonb_build_object('id', test.id(p_variant),
    'label', 'Standard', 'is_default', true))
$$;
grant execute on function test.std(text) to authenticated, anon;

-- 1-3. Produit créé avec 25 unités : stock 25, UN mouvement initial, valeur.
do $$
declare
  r jsonb;
  r2 jsonb;
  v_payload jsonb := test.create_payload('Pagne wax', test.std('p25_std'),
    jsonb_build_array(jsonb_build_object('variant_id', test.id('p25_std'),
      'quantity', 25, 'unit_cost', 2000)));
begin
  perform test.as_user(test.id('a'));
  r := test.op('product.create', 'product', test.id('p25'), v_payload, test.id('p25_op'));
  perform test.eq(r ->> 'status', 'accepted', 'création acceptée');
  perform test.eq(pg_catalog.jsonb_array_length(r -> 'movements'), 1, 'un mouvement renvoyé');

  -- 11. Nouvelle tentative (même opération) : reçu rejoué, aucun doublon.
  r2 := test.op('product.create', 'product', test.id('p25'), v_payload, test.id('p25_op'));
  perform test.eq(r2, r, 'reçu identique au rejeu');
  -- Une AUTRE opération sur le même produit est refusée (pas de double stock).
  r2 := test.op('product.create', 'product', test.id('p25'), v_payload);
  perform test.eq(r2 ->> 'status', 'conflict', 'seconde création refusée');
  perform test.eq(r2 ->> 'conflict_code', 'product_already_exists', 'motif du refus');
  perform test.as_admin();

  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('p25_std')),
    25.000::numeric(18,3), 'stock égal à 25');
  perform test.eq((select count(*) from public.stock_movements where product_id = test.id('p25')),
    1::bigint, 'un seul mouvement');
  perform test.eq((select movement_type || ':' || quantity::text || ':' || notes
    from public.stock_movements where product_id = test.id('p25')),
    'opening_balance:25.000:Entrée de stock initiale', 'mouvement initial identifiable');
  perform test.eq((select owner_id from public.stock_movements where product_id = test.id('p25')),
    test.id('a'), 'propriétaire du mouvement');
  perform test.eq((select occurred_at from public.stock_movements where product_id = test.id('p25')),
    '2026-11-24T08:00:00Z'::timestamptz, 'date de l''opération');
  -- 8. Valorisation : 25 × 2 000 = 50 000 au coût moyen pondéré.
  perform test.eq((select average_cost from public.stock_balances where variant_id = test.id('p25_std')),
    2000.00::numeric(18,2), 'coût moyen initial');
  perform test.eq((select total_cost from public.stock_movements where product_id = test.id('p25')),
    50000.00::numeric(18,2), 'valeur du stock initial');

  -- Le coût moyen pondéré existant s'applique ensuite : 25 à 3 000 → 2 500.
  perform test.as_user(test.id('a'));
  r := test.op('stock.entry', 'purchase', gen_random_uuid(), jsonb_build_object(
    'items', jsonb_build_array(jsonb_build_object('variant_id', test.id('p25_std'),
      'quantity', 25, 'unit_cost', 3000)), 'paid_amount', 0));
  perform test.as_admin();
  perform test.eq((select quantity::text || '@' || average_cost::text from public.stock_balances
    where variant_id = test.id('p25_std')), '50.000@2500.00', 'coût moyen pondéré inchangé');
end;
$$;

-- 4. Création explicite à zéro : produit créé, aucun mouvement.
do $$
declare r jsonb;
begin
  perform test.as_user(test.id('a'));
  r := test.op('product.create', 'product', test.id('p0'), test.create_payload('Foulard',
    test.std('p0_std'), jsonb_build_array(jsonb_build_object('variant_id', test.id('p0_std'),
      'quantity', 0))));
  perform test.eq(r ->> 'status', 'accepted', 'création à zéro');
  perform test.as_admin();
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('p0_std')),
    0.000::numeric(18,3), 'stock à zéro');
  perform test.eq((select count(*) from public.stock_movements where product_id = test.id('p0')),
    0::bigint, 'aucun mouvement pour zéro');
end;
$$;

-- 5. Quantité négative refusée : RIEN n'est créé (atomicité).
do $$
begin
  perform test.as_user(test.id('a'));
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.create', 'product', %L,
    test.create_payload('Négatif', test.std('pneg_std'), jsonb_build_array(
      jsonb_build_object('variant_id', test.id('pneg_std'), 'quantity', -5)))) $q$,
    test.id('pneg')), 'initial_stock_invalid');
  perform test.as_admin();
  perform test.eq((select count(*) from public.products where id = test.id('pneg')), 0::bigint,
    'aucun produit sans son stock');
  perform test.eq((select count(*) from public.product_variants where product_id = test.id('pneg')),
    0::bigint, 'aucune taille orpheline');
end;
$$;

-- 6-7. Tailles avec quantités individuelles : total 27, sans double comptage.
do $$
declare r jsonb;
begin
  perform test.as_user(test.id('a'));
  r := test.op('product.create', 'product', test.id('psz'), test.create_payload('Robe',
    jsonb_build_array(
      jsonb_build_object('id', test.id('psz_s'), 'label', 'S', 'sort_order', 0),
      jsonb_build_object('id', test.id('psz_m'), 'label', 'M', 'sort_order', 1),
      jsonb_build_object('id', test.id('psz_l'), 'label', 'L', 'sort_order', 2),
      jsonb_build_object('id', test.id('psz_xl'), 'label', 'XL', 'sort_order', 3)),
    jsonb_build_array(
      jsonb_build_object('variant_id', test.id('psz_s'), 'quantity', 5),
      jsonb_build_object('variant_id', test.id('psz_m'), 'quantity', 10),
      jsonb_build_object('variant_id', test.id('psz_l'), 'quantity', 8),
      jsonb_build_object('variant_id', test.id('psz_xl'), 'quantity', 4))));
  perform test.eq(r ->> 'status', 'accepted', 'création avec tailles');
  perform test.as_admin();
  perform test.eq((select string_agg(v.label || '=' || b.quantity::int::text, ',' order by v.sort_order)
    from public.product_variants v join public.stock_balances b on b.variant_id = v.id
    where v.product_id = test.id('psz')), 'S=5,M=10,L=8,XL=4', 'quantités par taille');
  perform test.eq((select sum(quantity) from public.stock_balances where product_id = test.id('psz')),
    27.000::numeric, 'total des tailles');
  perform test.eq((select count(*) from public.product_variants where product_id = test.id('psz')),
    4::bigint, 'pas de taille Standard en plus');
  perform test.eq((select count(*) from public.stock_movements where product_id = test.id('psz')),
    4::bigint, 'un mouvement par taille');
  -- Sans unit_cost explicite : prix d'achat du produit (règle existante).
  perform test.eq((select sum(total_cost) from public.stock_movements where product_id = test.id('psz')),
    54000.00::numeric, 'valeur 27 × 2 000');
end;
$$;

-- Taille d'un autre produit dans le stock initial : refus, rien n'est créé.
do $$
begin
  perform test.as_user(test.id('a'));
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.create', 'product', %L,
    test.create_payload('Mauvaise taille', test.std('pbad_std'), jsonb_build_array(
      jsonb_build_object('variant_id', test.id('shirt_s'), 'quantity', 3)))) $q$,
    test.id('pbad')), 'variant_product_mismatch');
  perform test.as_admin();
  perform test.eq((select count(*) from public.products where id = test.id('pbad')), 0::bigint,
    'aucun produit partiel');
  perform test.eq((select count(*) from public.stock_movements where product_id = test.id('shirt')
    and movement_type = 'opening_balance' and notes = 'Entrée de stock initiale'), 0::bigint,
    'aucun mouvement sur le produit visé');
end;
$$;

-- 12. Isolation entre utilisateurs.
do $$
declare
  r jsonb;
  v_pb uuid := test.id('pb');
begin
  perform test.as_user(test.id('b'));
  -- B ne voit ni le produit ni les mouvements initiaux de A.
  perform test.eq((select count(*) from public.products where id in
    (test.id('p25'), test.id('psz'))), 0::bigint, 'produits de A invisibles');
  perform test.eq((select count(*) from public.stock_movements where product_id in
    (test.id('p25'), test.id('psz'))), 0::bigint, 'mouvements de A invisibles');
  -- B ne peut ni réutiliser l'identifiant de A, ni alimenter une taille de A.
  r := test.op('product.create', 'product', test.id('p25'), test.create_payload('Copie',
    test.std('pb_std'), jsonb_build_array(jsonb_build_object('variant_id', test.id('pb_std'),
      'quantity', 1))));
  perform test.eq(r ->> 'status', 'conflict', 'identifiant de A refusé');
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.create', 'product', %L,
    test.create_payload('Vol', test.std('pb_std'), jsonb_build_array(
      jsonb_build_object('variant_id', test.id('p25_std'), 'quantity', 99)))) $q$,
    test.id('pb')), 'variant_product_mismatch');
  -- Aucun appel direct de la fonction interne.
  perform test.expect_error(pg_catalog.format(
    'select public.apply_product_create(%L, %L, gen_random_uuid(), ''{}''::jsonb)',
    test.id('b'), test.id('pb')), 'permission denied');
  perform test.as_admin();
  perform test.eq((select quantity from public.stock_balances where variant_id = test.id('p25_std')),
    50.000::numeric(18,3), 'stock de A intact');
  perform test.eq((select count(*) from public.products where id = test.id('pb')), 0::bigint,
    'rien de créé pour B');
  execute 'set role anon';
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.create', 'product', %L,
    '{"name":"x"}') $q$, v_pb), 'permission denied');
  execute 'reset role';
end;
$$;
