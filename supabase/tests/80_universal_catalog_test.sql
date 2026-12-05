-- Catalogue universel (migration 20261125000100) : produits de tous secteurs,
-- catégories et unités propres à chaque commerçant, caractéristiques
-- facultatives, compatibilité avec les produits existants.

create function test.unit_of(p_owner uuid, p_name text) returns uuid language sql stable as $$
  select id from public.product_units where owner_id = p_owner and name = p_name
$$;
grant execute on function test.unit_of(uuid, text) to authenticated;

-- A. Dépôt de boissons : unités Bouteille / Pack créées par le commerçant,
--    catégorie libre, vente en bouteilles.
do $$
declare
  v_bottle uuid := gen_random_uuid();
  v_pack uuid := gen_random_uuid();
  v_cat uuid := gen_random_uuid();
  v_water uuid := gen_random_uuid();
  v_water_std uuid := gen_random_uuid();
  v_pack_product uuid := gen_random_uuid();
  v_pack_std uuid := gen_random_uuid();
  r jsonb;
begin
  perform test.as_user(test.id('a'));
  r := test.op('unit.upsert', 'product_unit', v_bottle, '{"name":"Bouteille","abbreviation":"btl","decimal_places":0}');
  perform test.eq(r ->> 'status', 'accepted', 'unité créée');
  perform test.op('unit.upsert', 'product_unit', v_pack, '{"name":"Pack","abbreviation":"pack"}');
  perform test.op('category.upsert', 'product_category', v_cat, '{"name":"Eaux"}');
  r := test.op('product.create', 'product', v_water, jsonb_build_object(
    'name', 'Eau minérale 1,5 L', 'category_id', v_cat, 'unit_id', v_bottle,
    'brand', 'Awa', 'purchase_price', 250, 'selling_price', 400,
    'variants', jsonb_build_array(jsonb_build_object('id', v_water_std, 'label', 'Standard', 'is_default', true)),
    'initial_stock', jsonb_build_array(jsonb_build_object('variant_id', v_water_std, 'quantity', 120, 'unit_cost', 250))));
  perform test.eq(r ->> 'status', 'accepted', 'eau créée');
  perform test.op('product.create', 'product', v_pack_product, jsonb_build_object(
    'name', 'Pack jus 6 × 33 cl', 'category_id', v_cat, 'unit_id', v_pack, 'selling_price', 3000,
    'variants', jsonb_build_array(jsonb_build_object('id', v_pack_std, 'label', 'Standard', 'is_default', true)),
    'initial_stock', jsonb_build_array(jsonb_build_object('variant_id', v_pack_std, 'quantity', 10, 'unit_cost', 2000))));
  -- Vente de 5 bouteilles.
  r := test.op('sale.post', 'sale', gen_random_uuid(), jsonb_build_object(
    'items', jsonb_build_array(jsonb_build_object('variant_id', v_water_std, 'quantity', 5)),
    'payments', jsonb_build_array(jsonb_build_object('amount', 2000))));
  perform test.eq((r ->> 'total_amount')::numeric, 2000.00, 'CA 5 × 400');
  perform test.eq((r ->> 'cost_of_goods_sold')::numeric, 1250.00, 'coût 5 × 250');
  perform test.as_admin();
  perform test.eq((select quantity from public.stock_balances where variant_id = v_water_std), 115.000,
    'stock 120 - 5 = 115 bouteilles');
  perform test.eq((select unit_id from public.products where id = v_water), v_bottle, 'unité enregistrée');
  perform test.eq((select brand from public.products where id = v_water), 'Awa', 'marque enregistrée');
  perform test.eq((select count(*) from public.stock_movements where product_id = v_water), 2::bigint,
    'historique : stock initial + vente');
end;
$$;

-- B. Quincaillerie : câble au mètre (décimales), ciment au sac.
do $$
declare
  v_meter uuid;
  v_bag uuid := gen_random_uuid();
  v_cable uuid := gen_random_uuid();
  v_cable_std uuid := gen_random_uuid();
  r jsonb;
begin
  perform test.as_user(test.id('a'));
  v_meter := test.unit_of(test.id('a'), 'Mètre');
  perform test.eq(v_meter is not null, true, 'unité Mètre par défaut');
  perform test.op('unit.upsert', 'product_unit', v_bag, '{"name":"Sac","abbreviation":"sac"}');
  perform test.op('product.create', 'product', v_cable, jsonb_build_object(
    'name', 'Câble électrique 2,5 mm²', 'unit_id', v_meter, 'selling_price', 600,
    'variants', jsonb_build_array(jsonb_build_object('id', v_cable_std, 'label', 'Standard', 'is_default', true)),
    'initial_stock', jsonb_build_array(jsonb_build_object('variant_id', v_cable_std, 'quantity', 100.5, 'unit_cost', 300))));
  r := test.op('sale.post', 'sale', gen_random_uuid(), jsonb_build_object(
    'items', jsonb_build_array(jsonb_build_object('variant_id', v_cable_std, 'quantity', 12.25)),
    'payments', jsonb_build_array(jsonb_build_object('amount', 7350))));
  perform test.eq((r ->> 'total_amount')::numeric, 7350.00, '12,25 m × 600');
  perform test.as_admin();
  perform test.eq((select quantity from public.stock_balances where variant_id = v_cable_std), 88.250,
    'stock 100,5 - 12,25 = 88,25 m');
  -- Décimales d'unité hors bornes : refusées.
  perform test.as_user(test.id('a'));
  perform test.expect_error($q$ select test.op('unit.upsert', 'product_unit', gen_random_uuid(),
    '{"name":"Micro","abbreviation":"µ","decimal_places":6}') $q$, 'unit_decimals_invalid');
  perform test.as_admin();
end;
$$;

-- C. Électroménager : caractéristiques facultatives, modification partielle.
do $$
declare
  v_fridge uuid := gen_random_uuid();
  r jsonb;
begin
  perform test.as_user(test.id('a'));
  perform test.op('product.upsert', 'product', v_fridge, jsonb_build_object(
    'name', 'Réfrigérateur 300 L', 'sku', 'REF-300', 'brand', 'Nasco', 'selling_price', 250000,
    'unit_id', test.unit_of(test.id('a'), 'Pièce'),
    'attributes', jsonb_build_array(
      jsonb_build_object('label', ' Garantie ', 'value', '12 mois'),
      jsonb_build_object('label', 'Capacité', 'value', '300 L'))));
  perform test.as_admin();
  perform test.eq((select attributes from public.products where id = v_fridge),
    '[{"label":"Garantie","value":"12 mois"},{"label":"Capacité","value":"300 L"}]'::jsonb,
    'caractéristiques nettoyées');
  -- Modification du prix seul : marque, unité et caractéristiques conservées.
  perform test.as_user(test.id('a'));
  perform test.op('product.upsert', 'product', v_fridge, '{"selling_price":245000}');
  perform test.as_admin();
  perform test.eq((select brand || '|' || jsonb_array_length(attributes)::text || '|' || (unit_id is not null)::text
    from public.products where id = v_fridge), 'Nasco|2|true', 'champs facultatifs conservés');
  -- Caractéristiques invalides : refus, produit inchangé.
  perform test.as_user(test.id('a'));
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.upsert', 'product', %L,
    '{"attributes":[{"label":"","value":"x"}]}') $q$, v_fridge), 'attributes_invalid');
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.upsert', 'product', %L,
    '{"attributes":"texte"}') $q$, v_fridge), 'attributes_invalid');
  -- Effacement explicite des caractéristiques.
  perform test.op('product.upsert', 'product', v_fridge, '{"attributes":[]}');
  perform test.as_admin();
  perform test.eq((select attributes from public.products where id = v_fridge), '[]'::jsonb, 'caractéristiques effacées');
end;
$$;

-- D. Vêtements : les produits existants (tailles) fonctionnent toujours.
do $$
begin
  perform test.eq((select count(*) from public.product_variants where product_id = test.id('shirt')) >= 4,
    true, 'tailles de la chemise conservées');
  perform test.eq((select attributes from public.products where id = test.id('shirt')), '[]'::jsonb,
    'produit existant : caractéristiques vides par défaut');
  perform test.eq((select brand is null and unit_id is null from public.products where id = test.id('shirt')),
    true, 'produit existant : aucune donnée imposée');
end;
$$;

-- E. Isolation : unités et catégories propres à chaque commerçant.
do $$
declare
  v_unit_a uuid := test.unit_of(test.id('a'), 'Bouteille');
  v_cat_a uuid := (select id from public.product_categories where owner_id = test.id('a') and name = 'Eaux');
begin
  perform test.as_user(test.id('b'));
  perform test.eq((select count(*) from public.product_units where name in ('Bouteille', 'Pack', 'Sac')), 0::bigint,
    'unités de A invisibles pour B');
  perform test.eq((select count(*) from public.product_categories where name = 'Eaux'), 0::bigint,
    'catégorie de A invisible pour B');
  -- B ne peut ni utiliser ni modifier l'unité / la catégorie de A.
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.upsert', 'product', gen_random_uuid(),
    jsonb_build_object('name', 'Intrus', 'unit_id', %L::uuid)) $q$, v_unit_a), 'products_owner_id_unit_id_fkey');
  perform test.expect_error(pg_catalog.format($q$ select test.op('product.upsert', 'product', gen_random_uuid(),
    jsonb_build_object('name', 'Intrus', 'category_id', %L::uuid)) $q$, v_cat_a), 'products_owner_id_category_id_fkey');
  perform test.expect_error(pg_catalog.format($q$ select test.op('unit.upsert', 'product_unit', %L,
    '{"name":"Piraté"}') $q$, v_unit_a), 'product_units_pkey');
  perform test.expect_error(pg_catalog.format($q$ select test.op('category.upsert', 'product_category', %L,
    '{"name":"Piraté"}') $q$, v_cat_a), 'product_categories_pkey');
  -- B crée librement ses propres « Bouteille » et « Eaux » : aucun conflit avec A.
  perform test.op('unit.upsert', 'product_unit', gen_random_uuid(), '{"name":"Bouteille","abbreviation":"btl"}');
  perform test.op('category.upsert', 'product_category', gen_random_uuid(), '{"name":"Eaux"}');
  perform test.as_admin();
  perform test.eq((select name from public.product_units where id = v_unit_a), 'Bouteille', 'unité de A intacte');
  perform test.eq((select count(*) from public.product_units where name = 'Bouteille'), 2::bigint,
    'une « Bouteille » par commerçant');
  -- Fonctions internes non exécutables.
  perform test.as_user(test.id('b'));
  perform test.expect_error($q$ select public.product_attributes('[]'::jsonb) $q$, 'permission denied');
  perform test.expect_error($q$ select public.apply_unit_upsert(auth.uid(), gen_random_uuid(), '{}'::jsonb, null) $q$,
    'permission denied');
  perform test.as_admin();
end;
$$;

select 'catalogue universel : OK' as result;
