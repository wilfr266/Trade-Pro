-- Catalogue universel (Trade Pro, tous secteurs de commerce).
--
-- Migration ADDITIVE, sans perte de données :
--   1. products.brand (marque / fabricant, facultative) et products.attributes
--      (caractéristiques libres « libellé : valeur », facultatives, vides
--      par défaut) ;
--   2. apply_product_upsert reprise de 20261119000100 À L'IDENTIQUE, avec en
--      plus l'unité (unit_id, déjà présente dans le schéma mais ignorée), la
--      marque et les caractéristiques ;
--   3. opération `unit.upsert` : chaque commerçant crée et désactive ses
--      propres unités (table product_units existante, isolée par owner_id).
-- La clé étrangère composite products(owner_id, unit_id) interdit d'utiliser
-- l'unité d'un autre commerçant. Aucune règle de stock ni de calcul n'est
-- modifiée : la quantité reste exprimée dans l'unité du produit.

alter table public.products
  add column if not exists brand text
    check (brand is null or length(btrim(brand)) between 1 and 120),
  add column if not exists attributes jsonb not null default '[]'::jsonb;

alter table public.products drop constraint if exists products_attributes_shape;
alter table public.products add constraint products_attributes_shape check (
  pg_catalog.jsonb_typeof(attributes) = 'array'
  and pg_catalog.jsonb_array_length(attributes) <= 20
);

-- Caractéristiques validées : tableau d'au plus 20 objets
-- {"label": texte 1-60, "value": texte 1-200} ; libellés et valeurs nettoyés.
create or replace function public.product_attributes(p_value jsonb)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_item jsonb;
  v_label text;
  v_value text;
  v_result jsonb := '[]'::jsonb;
begin
  if p_value is null or p_value = 'null'::jsonb then
    return '[]'::jsonb;
  end if;
  if pg_catalog.jsonb_typeof(p_value) <> 'array' or pg_catalog.jsonb_array_length(p_value) > 20 then
    perform public.raise_rule('attributes_invalid');
  end if;
  for v_item in select value from pg_catalog.jsonb_array_elements(p_value) loop
    if pg_catalog.jsonb_typeof(v_item) <> 'object' then
      perform public.raise_rule('attributes_invalid');
    end if;
    v_label := public.json_text(v_item, 'label');
    v_value := public.json_text(v_item, 'value');
    if v_label is null or v_value is null
       or pg_catalog.length(v_label) > 60 or pg_catalog.length(v_value) > 200 then
      perform public.raise_rule('attributes_invalid');
    end if;
    v_result := v_result || pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('label', v_label, 'value', v_value));
  end loop;
  return v_result;
end;
$$;

-- Unités du commerçant (création, renommage, désactivation).
create or replace function public.apply_unit_upsert(p_owner_id uuid, p_id uuid, p_payload jsonb, p_base text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.product_units%rowtype;
  v_decimals smallint := (p_payload ->> 'decimal_places')::smallint;
begin
  if v_decimals is not null and (v_decimals < 0 or v_decimals > 3) then
    perform public.raise_rule('unit_decimals_invalid');
  end if;
  select * into v_row from public.product_units where owner_id = p_owner_id and id = p_id for update;
  if found then
    perform public.check_base_version(p_base, v_row.updated_at);
    update public.product_units set
      name = coalesce(public.json_text(p_payload, 'name'), name),
      abbreviation = coalesce(public.json_text(p_payload, 'abbreviation'), abbreviation),
      decimal_places = coalesce(v_decimals, decimal_places),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, is_active)
    where owner_id = p_owner_id and id = p_id returning * into v_row;
  else
    if p_base is not null then perform public.raise_conflict('entity_missing'); end if;
    insert into public.product_units(id, owner_id, name, abbreviation, decimal_places, is_active)
    values (p_id, p_owner_id, public.json_text(p_payload, 'name'),
      coalesce(public.json_text(p_payload, 'abbreviation'), public.json_text(p_payload, 'name')),
      coalesce(v_decimals, 0), coalesce((p_payload ->> 'is_active')::boolean, true))
    returning * into v_row;
  end if;
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_row.updated_at::text);
end;
$$;

-- Produit et tailles/variantes : version 20261119000100 + unité, marque,
-- caractéristiques.
create or replace function public.apply_product_upsert(p_owner_id uuid, p_id uuid, p_payload jsonb, p_base text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_product public.products%rowtype;
  v_existing public.product_variants%rowtype;
  v_item record;
  v_variant_id uuid;
  v_is_new boolean := false;
  v_variants jsonb := '[]'::jsonb;
begin
  select * into v_product from public.products where owner_id = p_owner_id and id = p_id for update;
  if found then
    perform public.check_base_version(p_base, v_product.updated_at);
    update public.products set
      name = coalesce(public.json_text(p_payload, 'name'), name),
      sku = case when p_payload ? 'sku' then public.json_text(p_payload, 'sku') else sku end,
      barcode = case when p_payload ? 'barcode' then public.json_text(p_payload, 'barcode') else barcode end,
      category_id = case when p_payload ? 'category_id' then public.json_uuid(p_payload, 'category_id') else category_id end,
      description = case when p_payload ? 'description' then public.json_text(p_payload, 'description') else description end,
      image_path = case when p_payload ? 'image_path' then public.json_text(p_payload, 'image_path') else image_path end,
      purchase_price = coalesce(public.json_numeric(p_payload, 'purchase_price'), purchase_price),
      selling_price = coalesce(public.json_numeric(p_payload, 'selling_price'), selling_price),
      minimum_stock = coalesce(public.json_numeric(p_payload, 'minimum_stock'), minimum_stock),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, is_active),
      unit_id = case when p_payload ? 'unit_id' then public.json_uuid(p_payload, 'unit_id') else unit_id end,
      brand = case when p_payload ? 'brand' then public.json_text(p_payload, 'brand') else brand end,
      attributes = case when p_payload ? 'attributes' then public.product_attributes(p_payload -> 'attributes') else attributes end
    where owner_id = p_owner_id and id = p_id;
  else
    if p_base is not null then perform public.raise_conflict('entity_missing'); end if;
    v_is_new := true;
    insert into public.products(id, owner_id, category_id, name, sku, barcode,
      description, image_path, purchase_price, selling_price, minimum_stock, is_active,
      unit_id, brand, attributes)
    values (p_id, p_owner_id, public.json_uuid(p_payload, 'category_id'),
      public.json_text(p_payload, 'name'), public.json_text(p_payload, 'sku'),
      public.json_text(p_payload, 'barcode'), public.json_text(p_payload, 'description'),
      public.json_text(p_payload, 'image_path'),
      coalesce(public.json_numeric(p_payload, 'purchase_price'), 0),
      coalesce(public.json_numeric(p_payload, 'selling_price'), 0),
      coalesce(public.json_numeric(p_payload, 'minimum_stock'), 0),
      coalesce((p_payload ->> 'is_active')::boolean, true),
      public.json_uuid(p_payload, 'unit_id'), public.json_text(p_payload, 'brand'),
      public.product_attributes(p_payload -> 'attributes'));
  end if;

  if pg_catalog.jsonb_typeof(p_payload -> 'variants') = 'array' then
    for v_item in select value, ordinality from pg_catalog.jsonb_array_elements(p_payload -> 'variants') with ordinality loop
      v_variant_id := coalesce(public.json_uuid(v_item.value, 'id'), gen_random_uuid());
      select * into v_existing from public.product_variants
      where owner_id = p_owner_id and id = v_variant_id for update;
      if found then
        if v_existing.product_id <> p_id then
          perform public.raise_rule('variant_product_mismatch');
        end if;
        update public.product_variants set
          label = coalesce(public.json_text(v_item.value, 'label'), label),
          sku = case when v_item.value ? 'sku' then public.json_text(v_item.value, 'sku') else sku end,
          barcode = case when v_item.value ? 'barcode' then public.json_text(v_item.value, 'barcode') else barcode end,
          selling_price = case when v_item.value ? 'selling_price' then public.json_numeric(v_item.value, 'selling_price') else selling_price end,
          purchase_price = case when v_item.value ? 'purchase_price' then public.json_numeric(v_item.value, 'purchase_price') else purchase_price end,
          minimum_stock = case when v_item.value ? 'minimum_stock' then public.json_numeric(v_item.value, 'minimum_stock') else minimum_stock end,
          sort_order = coalesce((v_item.value ->> 'sort_order')::smallint, sort_order),
          is_active = coalesce((v_item.value ->> 'is_active')::boolean, is_active)
        where owner_id = p_owner_id and id = v_variant_id;
      else
        insert into public.product_variants(id, owner_id, product_id, label, is_default,
          sku, barcode, selling_price, purchase_price, minimum_stock, sort_order, is_active)
        values (v_variant_id, p_owner_id, p_id,
          coalesce(public.json_text(v_item.value, 'label'), 'Standard'),
          coalesce((v_item.value ->> 'is_default')::boolean, false),
          public.json_text(v_item.value, 'sku'), public.json_text(v_item.value, 'barcode'),
          public.json_numeric(v_item.value, 'selling_price'),
          public.json_numeric(v_item.value, 'purchase_price'),
          public.json_numeric(v_item.value, 'minimum_stock'),
          coalesce((v_item.value ->> 'sort_order')::smallint, (v_item.ordinality - 1)::smallint),
          coalesce((v_item.value ->> 'is_active')::boolean, true));
      end if;
      v_variants := v_variants || pg_catalog.to_jsonb(v_variant_id::text);
    end loop;
  end if;

  if v_is_new and not exists (
    select 1 from public.product_variants where owner_id = p_owner_id and product_id = p_id
  ) then
    insert into public.product_variants(id, owner_id, product_id, label, is_default)
    values (coalesce(public.json_uuid(p_payload, 'default_variant_id'), gen_random_uuid()),
      p_owner_id, p_id, 'Standard', true)
    returning id into v_variant_id;
    v_variants := v_variants || pg_catalog.to_jsonb(v_variant_id::text);
  end if;

  update public.products set updated_at = pg_catalog.now()
  where owner_id = p_owner_id and id = p_id returning * into v_product;
  return pg_catalog.jsonb_build_object('status', 'accepted',
    'server_version', v_product.updated_at::text, 'variant_ids', v_variants);
end;
$$;

create or replace function public.apply_sync_operation(
  p_operation_id uuid,
  p_entity_type text,
  p_entity_id uuid,
  p_operation_type text,
  p_payload jsonb,
  p_base_server_version text,
  p_client_updated_at timestamptz
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_owner_id uuid := auth.uid();
  v_response jsonb;
  v_prior_request jsonb;
  v_request jsonb;
begin
  if v_owner_id is null then
    raise exception using errcode = '28000', message = 'authentication_required';
  end if;
  if p_operation_id is null or p_entity_id is null or pg_catalog.jsonb_typeof(p_payload) <> 'object' then
    raise exception using errcode = '22023', message = 'operation_invalid';
  end if;
  v_request := pg_catalog.jsonb_build_object(
    'entity_type', p_entity_type, 'entity_id', p_entity_id,
    'operation_type', p_operation_type, 'payload', p_payload,
    'base_server_version', p_base_server_version, 'client_updated_at', p_client_updated_at);

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner_id::text || ':' || p_operation_id::text, 0));
  select response, request into v_response, v_prior_request from public.sync_receipts
  where owner_id = v_owner_id and operation_id = p_operation_id;
  if found then
    if v_prior_request is distinct from v_request then
      raise exception using errcode = '22000', message = 'idempotency_key_reused';
    end if;
    return v_response;
  end if;

  begin
    case p_operation_type
      when 'settings.update' then
        perform public.require_entity_type(p_entity_type, array['business_settings']);
        if p_entity_id <> v_owner_id then
          raise exception using errcode = '42501', message = 'owner_mismatch';
        end if;
        v_response := public.apply_settings_update(v_owner_id, p_payload, p_base_server_version);
      when 'unit.upsert' then
        perform public.require_entity_type(p_entity_type, array['product_unit']);
        v_response := public.apply_unit_upsert(v_owner_id, p_entity_id, p_payload, p_base_server_version);
      when 'category.upsert' then
        perform public.require_entity_type(p_entity_type, array['product_category']);
        v_response := public.apply_category_upsert(v_owner_id, p_entity_id, p_payload, p_base_server_version);
      when 'product.upsert' then
        perform public.require_entity_type(p_entity_type, array['product']);
        v_response := public.apply_product_upsert(v_owner_id, p_entity_id, p_payload, p_base_server_version);
      when 'product.create' then
        perform public.require_entity_type(p_entity_type, array['product']);
        v_response := public.apply_product_create(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'customer.upsert' then
        perform public.require_entity_type(p_entity_type, array['customer']);
        v_response := public.apply_customer_upsert(v_owner_id, p_entity_id, p_payload, p_base_server_version);
      when 'expense_category.upsert' then
        perform public.require_entity_type(p_entity_type, array['expense_category']);
        v_response := public.apply_expense_category_upsert(v_owner_id, p_entity_id, p_payload, p_base_server_version);
      when 'stock.entry', 'purchase.receive' then
        perform public.require_entity_type(p_entity_type, array['purchase']);
        v_response := public.apply_stock_entry(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'stock.adjust' then
        perform public.require_entity_type(p_entity_type, array['product_variant', 'product']);
        v_response := public.apply_stock_movement(v_owner_id, p_entity_type, p_entity_id, p_operation_id, p_payload);
      when 'inventory.validate' then
        perform public.require_entity_type(p_entity_type, array['inventory_session']);
        v_response := public.apply_inventory_count(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'sale.post' then
        perform public.require_entity_type(p_entity_type, array['sale']);
        v_response := public.apply_sale_post(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'sale.cancel' then
        perform public.require_entity_type(p_entity_type, array['sale']);
        v_response := public.apply_sale_cancel(v_owner_id, p_entity_id, p_operation_id, p_payload, p_base_server_version);
      when 'sale.return' then
        perform public.require_entity_type(p_entity_type, array['sale_return']);
        v_response := public.apply_sale_return(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'payment.record' then
        perform public.require_entity_type(p_entity_type, array['payment']);
        v_response := public.apply_payment(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'customer.payment' then
        perform public.require_entity_type(p_entity_type, array['customer']);
        v_response := public.apply_customer_payment(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'order.upsert' then
        perform public.require_entity_type(p_entity_type, array['order']);
        v_response := public.apply_order_upsert(v_owner_id, p_entity_id, p_operation_id, p_payload, p_base_server_version);
      when 'order.set_status' then
        perform public.require_entity_type(p_entity_type, array['order']);
        v_response := public.apply_order_status(v_owner_id, p_entity_id, p_operation_id, p_payload, p_base_server_version);
      when 'order.deliver' then
        perform public.require_entity_type(p_entity_type, array['order']);
        v_response := public.apply_order_deliver(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'order.cancel' then
        perform public.require_entity_type(p_entity_type, array['order']);
        v_response := public.apply_order_cancel(v_owner_id, p_entity_id, p_operation_id, p_payload, p_base_server_version);
      when 'expense.record' then
        perform public.require_entity_type(p_entity_type, array['expense']);
        v_response := public.apply_expense_record(v_owner_id, p_entity_id, p_operation_id, p_payload);
      when 'expense.cancel' then
        perform public.require_entity_type(p_entity_type, array['expense']);
        v_response := public.apply_expense_cancel(v_owner_id, p_entity_id, p_operation_id, p_payload);
      else
        raise exception using errcode = '22023', message = 'operation_type_unsupported';
    end case;
  exception when sqlstate '40001' then
    -- Conflit métier : toutes les écritures de l'opération sont annulées et le
    -- reçu de conflit est conservé pour une résolution explicite.
    v_response := pg_catalog.jsonb_build_object('status', 'conflict', 'conflict_code', sqlerrm);
  end;

  v_response := v_response || pg_catalog.jsonb_build_object(
    'operation_id', p_operation_id, 'entity_id', p_entity_id);
  insert into public.sync_receipts(owner_id, operation_id, entity_type, entity_id,
    operation_type, status, server_version, request, response)
  values (v_owner_id, p_operation_id, p_entity_type, p_entity_id, p_operation_type,
    v_response ->> 'status', nullif(v_response ->> 'server_version', ''), v_request, v_response);
  perform public.write_audit_log(v_owner_id, 'sync.' || (v_response ->> 'status'), p_entity_type,
    p_entity_id, p_operation_id, pg_catalog.jsonb_build_object('operation_type', p_operation_type));
  return v_response;
end;
$$;

-- Fonctions internes : jamais exécutables par les clients.
revoke execute on function public.product_attributes(jsonb) from public, anon, authenticated;
revoke execute on function public.apply_unit_upsert(uuid, uuid, jsonb, text) from public, anon, authenticated;
revoke execute on function public.apply_product_upsert(uuid, uuid, jsonb, text) from public, anon, authenticated;
