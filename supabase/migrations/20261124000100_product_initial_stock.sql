-- Correction Tome 7 : création d'un produit AVEC son stock initial.
--
-- Nouvelle opération de synchronisation `product.create` : le produit, ses
-- tailles et un mouvement « opening_balance » (Stock initial) par taille sont
-- écrits dans UNE transaction. Soit tout est enregistré, soit rien.
--
-- Migration ADDITIVE : aucune table, aucune donnée, aucune règle existante
-- n'est modifiée. `apply_sync_operation` est reprise à l'identique de
-- 20261119000100 avec un seul cas supplémentaire ; ses droits sont conservés
-- par `create or replace`. Le coût moyen pondéré reste celui de
-- `post_stock_movement`, inchangé.
--
-- Idempotence : une nouvelle tentative de la même opération renvoie le reçu
-- de `sync_receipts` (aucun second mouvement). Une autre opération sur le
-- même identifiant de produit est refusée (conflit `product_already_exists`),
-- ce qui interdit tout double comptage du stock initial.

create or replace function public.apply_product_create(
  p_owner_id uuid,
  p_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_line record;
  v_variant public.product_variants%rowtype;
  v_quantity numeric;
  v_result jsonb;
  v_movement jsonb;
  v_movements jsonb := '[]'::jsonb;
  v_seen uuid[] := '{}';
  v_at timestamptz := coalesce((p_payload ->> 'occurred_at')::timestamptz, pg_catalog.now());
begin
  if exists (select 1 from public.products where id = p_id) then
    perform public.raise_conflict('product_already_exists');
  end if;
  if p_payload ? 'initial_stock'
     and pg_catalog.jsonb_typeof(p_payload -> 'initial_stock') is distinct from 'array' then
    perform public.raise_rule('initial_stock_invalid');
  end if;

  -- 1. Produit et tailles : logique existante, sans version de base.
  v_result := public.apply_product_upsert(p_owner_id, p_id,
    p_payload - 'initial_stock' - 'occurred_at', null);

  -- 2. Stock initial : mouvements par le système de mouvements existant.
  for v_line in
    select value from pg_catalog.jsonb_array_elements(
      coalesce(p_payload -> 'initial_stock', '[]'::jsonb))
  loop
    v_quantity := public.json_numeric(v_line.value, 'quantity');
    if v_quantity is null or v_quantity < 0 then
      perform public.raise_rule('initial_stock_invalid');
    end if;
    select * into v_variant from public.product_variants
    where owner_id = p_owner_id and product_id = p_id
      and id = public.json_uuid(v_line.value, 'variant_id');
    if not found then
      perform public.raise_rule('variant_product_mismatch');
    end if;
    if v_variant.id = any(v_seen) then
      perform public.raise_rule('initial_stock_invalid');
    end if;
    v_seen := v_seen || v_variant.id;
    if v_quantity > 0 then
      v_movement := public.post_stock_movement(
        p_owner_id, v_variant.id, 'opening_balance', v_quantity,
        public.json_numeric(v_line.value, 'unit_cost'), 'manual', p_id,
        p_operation_id::text || ':' || v_variant.id::text, p_operation_id,
        coalesce(public.json_text(v_line.value, 'notes'), 'Entrée de stock initiale'),
        v_at, null);
      v_movements := v_movements || v_movement;
    end if;
  end loop;

  perform public.write_audit_log(p_owner_id, 'product.create', 'product', p_id,
    p_operation_id, pg_catalog.jsonb_build_object(
      'initial_quantity', (select coalesce(sum((m ->> 'quantity_after')::numeric), 0)
                           from pg_catalog.jsonb_array_elements(v_movements) m)));
  return v_result || pg_catalog.jsonb_build_object('movements', v_movements);
end;
$$;

revoke execute on function public.apply_product_create(uuid, uuid, uuid, jsonb)
  from public, anon, authenticated;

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
