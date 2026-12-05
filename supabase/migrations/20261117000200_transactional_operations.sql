create or replace function public.next_document_number(p_owner_id uuid, p_document_type text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_prefix text;
  v_value bigint;
  v_padding smallint;
begin
  if p_owner_id is distinct from auth.uid() then
    raise exception using errcode = '42501', message = 'owner_mismatch';
  end if;

  update public.document_sequences
  set next_value = next_value + 1, updated_at = pg_catalog.now()
  where owner_id = p_owner_id and document_type = p_document_type
  returning prefix, next_value - 1, padding into v_prefix, v_value, v_padding;

  if not found then
    raise exception using errcode = 'P0002', message = 'document_sequence_missing';
  end if;

  return v_prefix || '-' || pg_catalog.lpad(v_value::text, v_padding, '0');
end;
$$;

create or replace function public.write_audit_log(
  p_owner_id uuid,
  p_action text,
  p_entity_type text,
  p_entity_id uuid,
  p_operation_id uuid,
  p_details jsonb default '{}'::jsonb
)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.audit_logs(owner_id, actor_id, action, entity_type, entity_id, operation_id, details)
  values (p_owner_id, auth.uid(), p_action, p_entity_type, p_entity_id, p_operation_id,
          coalesce(p_details, '{}'::jsonb));
$$;

create or replace function public.apply_sale_post(
  p_owner_id uuid,
  p_sale_id uuid,
  p_operation_id uuid,
  p_payload jsonb,
  p_base_server_version text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sale public.sales%rowtype;
  v_item record;
  v_product public.products%rowtype;
  v_balance public.stock_balances%rowtype;
  v_location_id uuid;
  v_allow_negative boolean;
  v_document_number text;
  v_customer_id uuid;
  v_quantity numeric(18,3);
  v_line_total numeric(18,2);
  v_subtotal numeric(18,2) := 0;
  v_discount numeric(18,2);
  v_total numeric(18,2);
  v_quantity_after numeric(18,3);
  v_updated_at timestamptz;
  v_stock_version bigint;
  v_balance_updated_at timestamptz;
  v_lines jsonb := '[]'::jsonb;
begin
  begin
    select * into v_sale from public.sales
    where owner_id = p_owner_id and id = p_sale_id for update;

    if found then
      if v_sale.status <> 'draft' then
        raise exception using errcode = '40001', message = 'document_not_draft';
      end if;
      if p_base_server_version is not null
         and p_base_server_version <> v_sale.updated_at::text then
        raise exception using errcode = '40001', message = 'document_version_conflict';
      end if;
      v_customer_id := v_sale.customer_id;
      v_discount := v_sale.discount_amount;
      v_location_id := null;
      select id into v_location_id from public.stock_locations
      where owner_id = p_owner_id and is_primary and is_active;
    else
      if p_base_server_version is not null then
        raise exception using errcode = '40001', message = 'document_missing_conflict';
      end if;
      if pg_catalog.jsonb_typeof(p_payload -> 'items') <> 'array'
         or pg_catalog.jsonb_array_length(p_payload -> 'items') = 0 then
        raise exception using errcode = '23514', message = 'sale_items_required';
      end if;

      v_customer_id := nullif(p_payload ->> 'customer_id', '')::uuid;
      v_discount := coalesce((p_payload ->> 'discount_amount')::numeric, 0);
      if v_discount < 0 then
        raise exception using errcode = '23514', message = 'discount_invalid';
      end if;
      v_document_number := public.next_document_number(p_owner_id, 'sale');
      insert into public.sales(owner_id, id, customer_id, document_number, sale_date, discount_amount, notes)
      values (
        p_owner_id,
        p_sale_id,
        v_customer_id,
        v_document_number,
        coalesce((p_payload ->> 'sale_date')::timestamptz, pg_catalog.now()),
        v_discount,
        nullif(p_payload ->> 'notes', '')
      ) returning * into v_sale;

      select id into v_location_id from public.stock_locations
      where owner_id = p_owner_id and is_primary and is_active;

      for v_item in select value from pg_catalog.jsonb_array_elements(p_payload -> 'items') loop
        v_quantity := (v_item.value ->> 'quantity')::numeric;
        if v_quantity <= 0 then
          raise exception using errcode = '23514', message = 'quantity_invalid';
        end if;
        select * into v_product from public.products
        where owner_id = p_owner_id
          and id = (v_item.value ->> 'product_id')::uuid
          and is_active and deleted_at is null;
        if not found then
          raise exception using errcode = '23503', message = 'product_unavailable';
        end if;
        select * into v_balance from public.stock_balances
        where owner_id = p_owner_id and product_id = v_product.id and location_id = v_location_id
        for update;
        if not found then
          raise exception using errcode = 'P0002', message = 'stock_balance_missing';
        end if;
        insert into public.sale_items(
          owner_id, sale_id, product_id, product_name_snapshot, sku_snapshot,
          quantity, unit_price, unit_cost
        ) values (
          p_owner_id, p_sale_id, v_product.id, v_product.name, v_product.sku,
          v_quantity, v_product.selling_price, v_balance.average_cost
        );
      end loop;
    end if;

    if not exists (
      select 1 from public.sale_items
      where owner_id = p_owner_id and sale_id = p_sale_id
    ) then
      raise exception using errcode = '23514', message = 'sale_items_required';
    end if;

    if v_location_id is null then
      raise exception using errcode = 'P0002', message = 'primary_location_missing';
    end if;

    select coalesce(allow_negative_stock, false) into v_allow_negative
    from public.business_settings where owner_id = p_owner_id;

    for v_item in
      select si.id, si.product_id, si.quantity
      from public.sale_items si
      where si.owner_id = p_owner_id and si.sale_id = p_sale_id
      order by si.id
    loop
      select * into v_product from public.products
      where owner_id = p_owner_id and id = v_item.product_id and is_active and deleted_at is null
      for update;
      select * into v_balance from public.stock_balances
      where owner_id = p_owner_id and product_id = v_item.product_id and location_id = v_location_id
      for update;
      if not found then
        raise exception using errcode = 'P0002', message = 'stock_balance_missing';
      end if;
      if not v_allow_negative and v_balance.quantity < v_item.quantity then
        raise exception using errcode = '23514', message = 'insufficient_stock';
      end if;

      v_quantity_after := v_balance.quantity - v_item.quantity;
      v_line_total := pg_catalog.round(v_item.quantity * v_product.selling_price, 2);
      v_subtotal := v_subtotal + v_line_total;
      update public.sale_items
      set product_name_snapshot = v_product.name,
          sku_snapshot = v_product.sku,
          unit_price = v_product.selling_price,
          unit_cost = v_balance.average_cost,
          line_total = v_line_total
      where owner_id = p_owner_id and id = v_item.id;

      update public.stock_balances
      set quantity = v_quantity_after, version = version + 1, updated_at = pg_catalog.now()
      where owner_id = p_owner_id and product_id = v_item.product_id and location_id = v_location_id
      returning version, updated_at into v_stock_version, v_balance_updated_at;

      insert into public.stock_movements(
        owner_id, product_id, location_id, movement_type, quantity, unit_cost,
        total_cost, quantity_before, quantity_after, reference_type, reference_id,
        idempotency_key, occurred_at
      ) values (
        p_owner_id, v_item.product_id, v_location_id, 'sale', v_item.quantity,
        v_balance.average_cost, pg_catalog.round(v_item.quantity * v_balance.average_cost, 2),
        v_balance.quantity, v_quantity_after, 'sale', p_sale_id,
        p_operation_id::text || ':' || v_item.id::text, pg_catalog.now()
      );
      v_lines := v_lines || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'product_id', v_item.product_id,
        'quantity', v_item.quantity,
        'quantity_after', v_quantity_after,
        'stock_version', v_stock_version
      ));
    end loop;

    v_discount := coalesce(v_discount, 0);
    if v_discount > v_subtotal then
      raise exception using errcode = '23514', message = 'discount_exceeds_subtotal';
    end if;
    v_total := pg_catalog.round(v_subtotal - v_discount, 0);

    update public.sales
    set subtotal = pg_catalog.round(v_subtotal, 2),
        discount_amount = pg_catalog.round(v_discount, 0),
        total_amount = v_total,
        paid_amount = 0,
        balance_due = v_total,
        credit_balance = 0,
        status = case when v_total = 0 then 'paid' else 'validated' end,
        validated_at = pg_catalog.now(),
        updated_at = pg_catalog.now()
    where owner_id = p_owner_id and id = p_sale_id
    returning updated_at, document_number into v_updated_at, v_document_number;

    perform public.write_audit_log(
      p_owner_id, 'sale.validated', 'sale', p_sale_id, p_operation_id,
      pg_catalog.jsonb_build_object('total_amount', v_total, 'currency', 'XOF')
    );

    return pg_catalog.jsonb_build_object(
      'status', 'accepted', 'operation_id', p_operation_id,
      'entity_id', p_sale_id, 'document_number', v_document_number,
      'server_version', v_updated_at::text, 'total_amount', v_total,
      'lines', v_lines
    );
  exception when sqlstate '40001' then
    return pg_catalog.jsonb_build_object(
      'status', 'conflict', 'operation_id', p_operation_id,
      'conflict_code', sqlerrm, 'entity_id', p_sale_id
    );
  end;
end;
$$;

create or replace function public.apply_purchase_receive(
  p_owner_id uuid,
  p_purchase_id uuid,
  p_operation_id uuid,
  p_payload jsonb,
  p_base_server_version text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_purchase public.purchases%rowtype;
  v_item record;
  v_product public.products%rowtype;
  v_balance public.stock_balances%rowtype;
  v_location_id uuid;
  v_document_number text;
  v_supplier_id uuid;
  v_quantity numeric(18,3);
  v_unit_cost numeric(18,2);
  v_line_total numeric(18,2);
  v_subtotal numeric(18,2) := 0;
  v_discount numeric(18,2);
  v_total numeric(18,2);
  v_average_cost numeric(18,2);
  v_quantity_after numeric(18,3);
  v_stock_version bigint;
  v_updated_at timestamptz;
  v_lines jsonb := '[]'::jsonb;
begin
  begin
    select * into v_purchase from public.purchases
    where owner_id = p_owner_id and id = p_purchase_id for update;
    if found then
      if v_purchase.status not in ('draft', 'recorded') then
        raise exception using errcode = '40001', message = 'purchase_not_receivable';
      end if;
      if p_base_server_version is not null
         and p_base_server_version <> v_purchase.updated_at::text then
        raise exception using errcode = '40001', message = 'document_version_conflict';
      end if;
      v_supplier_id := v_purchase.supplier_id;
      v_discount := v_purchase.discount_amount;
    else
      if p_base_server_version is not null then
        raise exception using errcode = '40001', message = 'document_missing_conflict';
      end if;
      if pg_catalog.jsonb_typeof(p_payload -> 'items') <> 'array'
         or pg_catalog.jsonb_array_length(p_payload -> 'items') = 0 then
        raise exception using errcode = '23514', message = 'purchase_items_required';
      end if;
      v_supplier_id := nullif(p_payload ->> 'supplier_id', '')::uuid;
      v_discount := coalesce((p_payload ->> 'discount_amount')::numeric, 0);
      if v_discount < 0 then
        raise exception using errcode = '23514', message = 'discount_invalid';
      end if;
      v_document_number := public.next_document_number(p_owner_id, 'purchase');
      insert into public.purchases(owner_id, id, supplier_id, document_number,
        purchase_date, discount_amount, notes, status)
      values (p_owner_id, p_purchase_id, v_supplier_id, v_document_number,
        coalesce((p_payload ->> 'purchase_date')::timestamptz, pg_catalog.now()),
        v_discount, nullif(p_payload ->> 'notes', ''), 'recorded')
      returning * into v_purchase;

      for v_item in select value from pg_catalog.jsonb_array_elements(p_payload -> 'items') loop
        v_quantity := (v_item.value ->> 'quantity')::numeric;
        v_unit_cost := (v_item.value ->> 'unit_cost')::numeric;
        if v_quantity <= 0 or v_unit_cost < 0 then
          raise exception using errcode = '23514', message = 'purchase_line_invalid';
        end if;
        select * into v_product from public.products
        where owner_id = p_owner_id and id = (v_item.value ->> 'product_id')::uuid
          and is_active and deleted_at is null for update;
        if not found then
          raise exception using errcode = '23503', message = 'product_unavailable';
        end if;
        insert into public.purchase_items(owner_id, purchase_id, product_id,
          product_name_snapshot, sku_snapshot, quantity, unit_cost, line_total)
        values (p_owner_id, p_purchase_id, v_product.id, v_product.name,
          v_product.sku, v_quantity, v_unit_cost,
          pg_catalog.round(v_quantity * v_unit_cost, 2));
      end loop;
    end if;

    select id into v_location_id from public.stock_locations
    where owner_id = p_owner_id and is_primary and is_active;
    if v_location_id is null then
      raise exception using errcode = 'P0002', message = 'primary_location_missing';
    end if;

    for v_item in
      select pi.id, pi.product_id, pi.quantity, pi.unit_cost
      from public.purchase_items pi
      where pi.owner_id = p_owner_id and pi.purchase_id = p_purchase_id
      order by pi.id
    loop
      select * into v_product from public.products
      where owner_id = p_owner_id and id = v_item.product_id for update;
      select * into v_balance from public.stock_balances
      where owner_id = p_owner_id and product_id = v_item.product_id and location_id = v_location_id
      for update;
      if not found then
        raise exception using errcode = 'P0002', message = 'stock_balance_missing';
      end if;

      v_quantity_after := v_balance.quantity + v_item.quantity;
      if v_balance.quantity <= 0 then
        v_average_cost := v_item.unit_cost;
      else
        v_average_cost := pg_catalog.round(
          ((v_balance.quantity * v_balance.average_cost) + (v_item.quantity * v_item.unit_cost))
          / v_quantity_after, 2
        );
      end if;
      v_line_total := pg_catalog.round(v_item.quantity * v_item.unit_cost, 2);
      v_subtotal := v_subtotal + v_line_total;
      update public.purchase_items set product_name_snapshot = v_product.name,
        sku_snapshot = v_product.sku, line_total = v_line_total
      where owner_id = p_owner_id and id = v_item.id;

      update public.stock_balances
      set quantity = v_quantity_after, average_cost = v_average_cost,
          version = version + 1, updated_at = pg_catalog.now()
      where owner_id = p_owner_id and product_id = v_item.product_id and location_id = v_location_id
      returning version into v_stock_version;

      update public.products set average_cost = v_average_cost,
        purchase_price = v_item.unit_cost, updated_at = pg_catalog.now()
      where owner_id = p_owner_id and id = v_item.product_id;

      insert into public.stock_movements(owner_id, product_id, location_id,
        movement_type, quantity, unit_cost, total_cost, quantity_before,
        quantity_after, reference_type, reference_id, idempotency_key)
      values (p_owner_id, v_item.product_id, v_location_id, 'purchase_receipt',
        v_item.quantity, v_item.unit_cost, v_line_total, v_balance.quantity,
        v_quantity_after, 'purchase', p_purchase_id,
        p_operation_id::text || ':' || v_item.id::text);
      v_lines := v_lines || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'product_id', v_item.product_id, 'quantity', v_item.quantity,
        'quantity_after', v_quantity_after, 'average_cost', v_average_cost,
        'stock_version', v_stock_version
      ));
    end loop;

    if not exists (
      select 1 from public.purchase_items
      where owner_id = p_owner_id and purchase_id = p_purchase_id
    ) then
      raise exception using errcode = '23514', message = 'purchase_items_required';
    end if;

    if v_discount > v_subtotal then
      raise exception using errcode = '23514', message = 'discount_exceeds_subtotal';
    end if;
    v_total := pg_catalog.round(v_subtotal - v_discount, 0);
    update public.purchases set subtotal = pg_catalog.round(v_subtotal, 2),
      discount_amount = pg_catalog.round(v_discount, 0), total_amount = v_total,
      paid_amount = 0, balance_due = v_total, status = 'received',
      received_at = pg_catalog.now(), updated_at = pg_catalog.now()
    where owner_id = p_owner_id and id = p_purchase_id
    returning updated_at, document_number into v_updated_at, v_document_number;

    perform public.write_audit_log(p_owner_id, 'purchase.received', 'purchase',
      p_purchase_id, p_operation_id,
      pg_catalog.jsonb_build_object('total_amount', v_total, 'currency', 'XOF'));
    return pg_catalog.jsonb_build_object('status', 'accepted',
      'operation_id', p_operation_id, 'entity_id', p_purchase_id,
      'document_number', v_document_number, 'server_version', v_updated_at::text,
      'total_amount', v_total, 'lines', v_lines);
  exception when sqlstate '40001' then
    return pg_catalog.jsonb_build_object('status', 'conflict',
      'operation_id', p_operation_id, 'entity_id', p_purchase_id,
      'conflict_code', sqlerrm);
  end;
end;
$$;

create or replace function public.apply_inventory_validation(
  p_owner_id uuid,
  p_session_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session public.inventory_sessions%rowtype;
  v_item record;
  v_snapshot public.inventory_items%rowtype;
  v_balance public.stock_balances%rowtype;
  v_location_id uuid;
  v_document_number text;
  v_quantity numeric(18,3);
  v_difference numeric(18,3);
  v_stock_version bigint;
  v_updated_at timestamptz;
  v_lines jsonb := '[]'::jsonb;
begin
  begin
    select * into v_session from public.inventory_sessions
    where owner_id = p_owner_id and id = p_session_id for update;
    if found then
      if v_session.status not in ('draft', 'in_progress') then
        raise exception using errcode = '40001', message = 'inventory_not_open';
      end if;
      v_location_id := v_session.location_id;
    else
      if pg_catalog.jsonb_typeof(p_payload -> 'items') <> 'array'
         or pg_catalog.jsonb_array_length(p_payload -> 'items') = 0 then
        raise exception using errcode = '23514', message = 'inventory_items_required';
      end if;
      v_location_id := nullif(p_payload ->> 'location_id', '')::uuid;
      if v_location_id is null then
        select id into v_location_id from public.stock_locations
        where owner_id = p_owner_id and is_primary and is_active;
      end if;
      if not exists (select 1 from public.stock_locations
        where owner_id = p_owner_id and id = v_location_id and is_active) then
        raise exception using errcode = '23503', message = 'location_unavailable';
      end if;
      v_document_number := public.next_document_number(p_owner_id, 'inventory');
      insert into public.inventory_sessions(owner_id, id, location_id, document_number, status)
      values (p_owner_id, p_session_id, v_location_id, v_document_number, 'in_progress')
      returning * into v_session;
    end if;

    for v_item in select value from pg_catalog.jsonb_array_elements(p_payload -> 'items') loop
      v_quantity := (v_item.value ->> 'counted_quantity')::numeric;
      if v_quantity < 0 then
        raise exception using errcode = '23514', message = 'counted_quantity_invalid';
      end if;
      select * into v_balance from public.stock_balances
      where owner_id = p_owner_id
        and product_id = (v_item.value ->> 'product_id')::uuid
        and location_id = v_location_id
      for update;
      if not found then
        raise exception using errcode = 'P0002', message = 'stock_balance_missing';
      end if;
      select * into v_snapshot from public.inventory_items
      where owner_id = p_owner_id and session_id = p_session_id
        and product_id = v_balance.product_id for update;
      if not found then
        raise exception using errcode = 'P0002', message = 'inventory_snapshot_missing';
      end if;
      if v_snapshot.expected_version <> v_balance.version then
        raise exception using errcode = '40001', message = 'stock_version_conflict';
      end if;
      v_difference := v_quantity - v_snapshot.expected_quantity;
      v_stock_version := v_balance.version;
      insert into public.inventory_items(owner_id, session_id, product_id,
        expected_quantity, expected_version, counted_quantity, difference, counted_at)
      values (p_owner_id, p_session_id, v_balance.product_id, v_snapshot.expected_quantity,
        v_snapshot.expected_version, v_quantity, v_difference, pg_catalog.now())
      on conflict (owner_id, session_id, product_id) do update
        set counted_quantity = excluded.counted_quantity,
            difference = excluded.difference,
            counted_at = excluded.counted_at;

      if v_difference <> 0 then
        update public.stock_balances set quantity = v_quantity, version = version + 1,
          updated_at = pg_catalog.now()
        where owner_id = p_owner_id and product_id = v_balance.product_id
          and location_id = v_location_id
        returning version into v_stock_version;

        insert into public.stock_movements(owner_id, product_id, location_id,
          movement_type, quantity, unit_cost, total_cost, quantity_before,
          quantity_after, reference_type, reference_id, idempotency_key)
        values (p_owner_id, v_balance.product_id, v_location_id,
          case when v_difference > 0 then 'positive_adjustment' else 'negative_adjustment' end,
          pg_catalog.abs(v_difference), v_balance.average_cost,
          pg_catalog.round(pg_catalog.abs(v_difference) * v_balance.average_cost, 2),
          v_balance.quantity, v_quantity, 'inventory', p_session_id,
          p_operation_id::text || ':' || v_balance.product_id::text);
      end if;
      v_lines := v_lines || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'product_id', v_balance.product_id, 'counted_quantity', v_quantity,
        'difference', v_difference, 'stock_version', v_stock_version));
    end loop;

    if exists (
      select 1 from public.inventory_items
      where owner_id = p_owner_id and session_id = p_session_id
        and counted_quantity is null
    ) then
      raise exception using errcode = '23514', message = 'inventory_count_incomplete';
    end if;

    update public.inventory_sessions set status = 'validated',
      validated_at = pg_catalog.now(), updated_at = pg_catalog.now()
    where owner_id = p_owner_id and id = p_session_id
    returning updated_at, document_number into v_updated_at, v_document_number;
    perform public.write_audit_log(p_owner_id, 'inventory.validated', 'inventory_session',
      p_session_id, p_operation_id, '{}'::jsonb);
    return pg_catalog.jsonb_build_object('status', 'accepted',
      'operation_id', p_operation_id, 'entity_id', p_session_id,
      'document_number', v_document_number, 'server_version', v_updated_at::text,
      'lines', v_lines);
  exception when sqlstate '40001' then
    return pg_catalog.jsonb_build_object('status', 'conflict',
      'operation_id', p_operation_id, 'entity_id', p_session_id,
      'conflict_code', sqlerrm);
  end;
end;
$$;

create or replace function public.apply_stock_adjustment(
  p_owner_id uuid,
  p_product_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_location_id uuid;
  v_movement_type text := p_payload ->> 'movement_type';
  v_quantity numeric(18,3) := (p_payload ->> 'quantity')::numeric;
  v_sign integer;
  v_balance public.stock_balances%rowtype;
  v_after numeric(18,3);
  v_stock_version bigint;
  v_allow_negative boolean;
begin
  if v_movement_type in ('positive_adjustment', 'opening_balance', 'customer_return') then
    v_sign := 1;
  elsif v_movement_type in ('negative_adjustment', 'loss', 'damage', 'internal_use', 'supplier_return') then
    v_sign := -1;
  else
    raise exception using errcode = '23514', message = 'movement_type_invalid';
  end if;
  if v_quantity <= 0 then
    raise exception using errcode = '23514', message = 'quantity_invalid';
  end if;
  v_location_id := nullif(p_payload ->> 'location_id', '')::uuid;
  if v_location_id is null then
    select id into v_location_id from public.stock_locations
    where owner_id = p_owner_id and is_primary and is_active;
  end if;
  select * into v_balance from public.stock_balances
  where owner_id = p_owner_id and product_id = p_product_id and location_id = v_location_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'stock_balance_missing';
  end if;
  v_after := v_balance.quantity + (v_sign * v_quantity);
  select allow_negative_stock into v_allow_negative from public.business_settings
  where owner_id = p_owner_id;
  if not v_allow_negative and v_after < 0 then
    raise exception using errcode = '23514', message = 'insufficient_stock';
  end if;

  update public.stock_balances set quantity = v_after, version = version + 1,
    updated_at = pg_catalog.now()
  where owner_id = p_owner_id and product_id = p_product_id and location_id = v_location_id
  returning version into v_stock_version;
  insert into public.stock_movements(owner_id, product_id, location_id, movement_type,
    quantity, unit_cost, total_cost, quantity_before, quantity_after,
    reference_type, reference_id, idempotency_key, notes)
  values (p_owner_id, p_product_id, v_location_id, v_movement_type, v_quantity,
    v_balance.average_cost, pg_catalog.round(v_quantity * v_balance.average_cost, 2),
    v_balance.quantity, v_after, 'adjustment', p_operation_id,
    p_operation_id::text, nullif(p_payload ->> 'notes', ''));
  perform public.write_audit_log(p_owner_id, 'stock.adjusted', 'product', p_product_id,
    p_operation_id, pg_catalog.jsonb_build_object('movement_type', v_movement_type));
  return pg_catalog.jsonb_build_object('status', 'accepted',
    'operation_id', p_operation_id, 'entity_id', p_product_id,
    'server_version', v_stock_version::text, 'quantity_after', v_after);
end;
$$;

create or replace function public.apply_payment(
  p_owner_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_document_type text := p_payload ->> 'document_type';
  v_document_id uuid := (p_payload ->> 'document_id')::uuid;
  v_amount numeric(18,2) := (p_payload ->> 'amount')::numeric;
  v_method text := p_payload ->> 'method';
  v_balance numeric(18,2);
  v_total_paid numeric(18,2);
  v_status text;
  v_currency text;
  v_updated_at timestamptz;
  v_payment_id uuid := coalesce(nullif(p_payload ->> 'payment_id', '')::uuid, gen_random_uuid());
begin
  if v_amount <= 0 then
    raise exception using errcode = '23514', message = 'payment_amount_invalid';
  end if;
  if v_method not in ('cash', 'wave', 'orange_money', 'mtn_money', 'deferred', 'other') then
    raise exception using errcode = '23514', message = 'payment_method_invalid';
  end if;

  if v_document_type = 'sale' then
    select balance_due into v_balance
    from public.sales where owner_id = p_owner_id and id = v_document_id
      and status in ('validated', 'partially_paid', 'paid') for update;
    if not found then raise exception using errcode = 'P0002', message = 'sale_unavailable'; end if;
  elsif v_document_type = 'purchase' then
    select balance_due into v_balance
    from public.purchases where owner_id = p_owner_id and id = v_document_id
      and status in ('recorded', 'received') for update;
    if not found then raise exception using errcode = 'P0002', message = 'purchase_unavailable'; end if;
  else
    raise exception using errcode = '23514', message = 'payment_document_type_invalid';
  end if;

  if v_amount > v_balance then
    raise exception using errcode = '23514', message = 'payment_exceeds_balance';
  end if;
  select currency_code into v_currency from public.business_settings where owner_id = p_owner_id;
  insert into public.payments(owner_id, id, purchase_id, sale_id, method, amount,
    currency_code, reference, notes, paid_at)
  values (p_owner_id, v_payment_id,
    case when v_document_type = 'purchase' then v_document_id end,
    case when v_document_type = 'sale' then v_document_id end,
    v_method, v_amount, v_currency, nullif(p_payload ->> 'reference', ''),
    nullif(p_payload ->> 'notes', ''),
    coalesce((p_payload ->> 'paid_at')::timestamptz, pg_catalog.now()));

  if v_document_type = 'sale' then
    select coalesce(sum(case when payment_type = 'refund' then -amount else amount end), 0)
    into v_total_paid from public.payments
    where owner_id = p_owner_id and sale_id = v_document_id and status = 'confirmed';
    update public.sales set paid_amount = v_total_paid,
      balance_due = greatest(0, total_amount - returned_amount - v_total_paid),
      credit_balance = greatest(0, returned_amount + v_total_paid - total_amount),
      status = case when total_amount - returned_amount - v_total_paid <= 0 then 'paid'
        when v_total_paid = 0 then 'validated' else 'partially_paid' end,
      updated_at = pg_catalog.now()
    where owner_id = p_owner_id and id = v_document_id
    returning updated_at into v_updated_at;
  else
    select coalesce(sum(amount), 0) into v_total_paid from public.payments
    where owner_id = p_owner_id and purchase_id = v_document_id and status = 'confirmed'
      and payment_type = 'charge';
    update public.purchases set paid_amount = v_total_paid,
      balance_due = total_amount - v_total_paid,
      updated_at = pg_catalog.now()
    where owner_id = p_owner_id and id = v_document_id
    returning updated_at into v_updated_at;
  end if;
  perform public.write_audit_log(p_owner_id, 'payment.recorded', 'payment', v_payment_id,
    p_operation_id, pg_catalog.jsonb_build_object('document_type', v_document_type,
      'document_id', v_document_id, 'amount', v_amount));
  return pg_catalog.jsonb_build_object('status', 'accepted',
    'operation_id', p_operation_id, 'entity_id', v_document_id,
    'payment_id', v_payment_id, 'server_version', v_updated_at::text,
    'paid_amount', v_total_paid);
end;
$$;

create or replace function public.apply_sale_return(
  p_owner_id uuid,
  p_sale_id uuid,
  p_return_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sale public.sales%rowtype;
  v_sale_item public.sale_items%rowtype;
  v_item record;
  v_balance public.stock_balances%rowtype;
  v_return_item_id uuid;
  v_location_id uuid;
  v_document_number text;
  v_quantity numeric(18,3);
  v_prior_returned numeric(18,3);
  v_requested_returned numeric(18,3);
  v_line_total numeric(18,2);
  v_return_total numeric(18,2) := 0;
  v_stock_version bigint;
  v_refund_amount numeric(18,2) := 0;
  v_refund_method text;
  v_net_paid numeric(18,2);
  v_updated_at timestamptz;
  v_lines jsonb := '[]'::jsonb;
  v_restock boolean := coalesce((p_payload ->> 'restock')::boolean, false);
begin
  begin
    select * into v_sale from public.sales
    where owner_id = p_owner_id and id = p_sale_id
      and status in ('validated', 'partially_paid', 'paid')
    for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'sale_unavailable_for_return';
    end if;
    if pg_catalog.jsonb_typeof(p_payload -> 'items') <> 'array'
       or pg_catalog.jsonb_array_length(p_payload -> 'items') = 0 then
      raise exception using errcode = '23514', message = 'return_items_required';
    end if;

    v_document_number := public.next_document_number(p_owner_id, 'sale_return');
    insert into public.sale_returns(owner_id, id, sale_id, document_number,
      restock, reason, status)
    values (p_owner_id, p_return_id, p_sale_id, v_document_number,
      v_restock, nullif(p_payload ->> 'reason', ''), 'draft');

    if v_restock then
      select id into v_location_id from public.stock_locations
      where owner_id = p_owner_id and is_primary and is_active;
      if v_location_id is null then
        raise exception using errcode = 'P0002', message = 'primary_location_missing';
      end if;
    end if;

    for v_item in select value from pg_catalog.jsonb_array_elements(p_payload -> 'items') loop
      v_quantity := (v_item.value ->> 'quantity')::numeric;
      if v_quantity <= 0 then
        raise exception using errcode = '23514', message = 'return_quantity_invalid';
      end if;
      select * into v_sale_item from public.sale_items
      where owner_id = p_owner_id and sale_id = p_sale_id
        and id = (v_item.value ->> 'sale_item_id')::uuid
      for update;
      if not found then
        raise exception using errcode = '23503', message = 'sale_item_not_found';
      end if;

      select coalesce(sum(ri.quantity), 0) into v_prior_returned
      from public.sale_return_items ri
      join public.sale_returns r on r.owner_id = ri.owner_id and r.id = ri.sale_return_id
      where ri.owner_id = p_owner_id and ri.sale_item_id = v_sale_item.id
        and r.status = 'validated';
      select coalesce(sum((entry.value ->> 'quantity')::numeric), 0)
      into v_requested_returned
      from pg_catalog.jsonb_array_elements(p_payload -> 'items') as entry(value)
      where (entry.value ->> 'sale_item_id')::uuid = v_sale_item.id;
      if v_prior_returned + v_requested_returned > v_sale_item.quantity then
        raise exception using errcode = '23514', message = 'return_exceeds_sold_quantity';
      end if;

      if v_sale.subtotal = 0 then
        v_line_total := 0;
      else
        v_line_total := pg_catalog.round(
          v_sale_item.line_total * v_quantity / v_sale_item.quantity
          * v_sale.total_amount / v_sale.subtotal,
          0
        );
      end if;
      v_return_total := v_return_total + v_line_total;
      v_return_item_id := gen_random_uuid();
      insert into public.sale_return_items(id, owner_id, sale_return_id,
        sale_item_id, product_id, quantity, unit_price, line_total)
      values (v_return_item_id, p_owner_id, p_return_id, v_sale_item.id,
        v_sale_item.product_id, v_quantity, v_sale_item.unit_price, v_line_total);

      if v_restock then
        select * into v_balance from public.stock_balances
        where owner_id = p_owner_id and product_id = v_sale_item.product_id
          and location_id = v_location_id
        for update;
        if not found then
          raise exception using errcode = 'P0002', message = 'stock_balance_missing';
        end if;
        update public.stock_balances set quantity = quantity + v_quantity,
          version = version + 1, updated_at = pg_catalog.now()
        where owner_id = p_owner_id and product_id = v_sale_item.product_id
          and location_id = v_location_id
        returning version into v_stock_version;
        insert into public.stock_movements(owner_id, product_id, location_id,
          movement_type, quantity, unit_cost, total_cost, quantity_before,
          quantity_after, reference_type, reference_id, idempotency_key)
        values (p_owner_id, v_sale_item.product_id, v_location_id, 'customer_return',
          v_quantity, v_balance.average_cost,
          pg_catalog.round(v_quantity * v_balance.average_cost, 2),
          v_balance.quantity, v_balance.quantity + v_quantity,
          'sale_return', p_return_id, p_operation_id::text || ':' || v_return_item_id::text);
      end if;

      v_lines := v_lines || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
        'sale_item_id', v_sale_item.id, 'product_id', v_sale_item.product_id,
        'quantity', v_quantity, 'line_total', v_line_total));
    end loop;

    v_return_total := pg_catalog.round(v_return_total, 0);
    v_refund_amount := coalesce((p_payload ->> 'refund_amount')::numeric, 0);
    if v_refund_amount < 0 or v_refund_amount > v_return_total then
      raise exception using errcode = '23514', message = 'refund_exceeds_return';
    end if;
    if v_refund_amount > 0 then
      v_refund_method := p_payload ->> 'refund_method';
      if v_refund_method not in ('cash', 'wave', 'orange_money', 'mtn_money', 'other') then
        raise exception using errcode = '23514', message = 'refund_method_invalid';
      end if;
      select coalesce(sum(case when payment_type = 'refund' then -amount else amount end), 0)
      into v_net_paid from public.payments
      where owner_id = p_owner_id and sale_id = p_sale_id and status = 'confirmed';
      if v_refund_amount > v_net_paid then
        raise exception using errcode = '23514', message = 'refund_exceeds_collected_amount';
      end if;
      insert into public.payments(owner_id, sale_id, sale_return_id, payment_type,
        method, amount, currency_code, reference, notes)
      select p_owner_id, p_sale_id, p_return_id, 'refund', v_refund_method,
        v_refund_amount, s.currency_code, nullif(p_payload ->> 'refund_reference', ''),
        'Refund for return ' || v_document_number
      from public.business_settings s where s.owner_id = p_owner_id;
    end if;

    update public.sale_returns set total_amount = v_return_total,
      status = 'validated', validated_at = pg_catalog.now(), updated_at = pg_catalog.now()
    where owner_id = p_owner_id and id = p_return_id;
    select coalesce(sum(case when payment_type = 'refund' then -amount else amount end), 0)
    into v_net_paid from public.payments
    where owner_id = p_owner_id and sale_id = p_sale_id and status = 'confirmed';
    update public.sales set returned_amount = returned_amount + v_return_total,
      paid_amount = v_net_paid,
      balance_due = greatest(0,
        total_amount - returned_amount - v_return_total - v_net_paid),
      credit_balance = greatest(0,
        returned_amount + v_return_total + v_net_paid - total_amount),
      status = case when total_amount - returned_amount - v_return_total - v_net_paid <= 0
        then 'paid' when v_net_paid = 0 then 'validated' else 'partially_paid' end,
      updated_at = pg_catalog.now()
    where owner_id = p_owner_id and id = p_sale_id
    returning updated_at into v_updated_at;
    perform public.write_audit_log(p_owner_id, 'sale.returned', 'sale_return',
      p_return_id, p_operation_id,
      pg_catalog.jsonb_build_object('restock', v_restock,
        'return_amount', v_return_total, 'refund_amount', v_refund_amount));
    return pg_catalog.jsonb_build_object('status', 'accepted',
      'operation_id', p_operation_id, 'entity_id', p_return_id,
      'document_number', v_document_number, 'server_version', v_updated_at::text,
      'return_amount', v_return_total, 'refund_amount', v_refund_amount,
      'lines', v_lines);
  exception when sqlstate '40001' then
    return pg_catalog.jsonb_build_object('status', 'conflict',
      'operation_id', p_operation_id, 'entity_id', p_return_id,
      'conflict_code', sqlerrm);
  end;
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
  v_status text;
  v_server_version text;
begin
  if v_owner_id is null then
    raise exception using errcode = '28000', message = 'authentication_required';
  end if;
  if p_operation_id is null or p_entity_id is null or pg_catalog.jsonb_typeof(p_payload) <> 'object' then
    raise exception using errcode = '22023', message = 'operation_invalid';
  end if;
  v_request := pg_catalog.jsonb_build_object(
    'entity_type', p_entity_type,
    'entity_id', p_entity_id,
    'operation_type', p_operation_type,
    'payload', p_payload,
    'base_server_version', p_base_server_version,
    'client_updated_at', p_client_updated_at
  );

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_owner_id::text || ':' || p_operation_id::text, 0)
  );
  select response, request into v_response, v_prior_request from public.sync_receipts
  where owner_id = v_owner_id and operation_id = p_operation_id;
  if found then
    if v_prior_request is distinct from v_request then
      raise exception using errcode = '22000', message = 'idempotency_key_reused';
    end if;
    return v_response;
  end if;

  case p_operation_type
    when 'sale.post' then
      if p_entity_type <> 'sale' then raise exception using errcode = '22023', message = 'entity_type_invalid'; end if;
      v_response := public.apply_sale_post(v_owner_id, p_entity_id, p_operation_id, p_payload, p_base_server_version);
    when 'purchase.receive' then
      if p_entity_type <> 'purchase' then raise exception using errcode = '22023', message = 'entity_type_invalid'; end if;
      v_response := public.apply_purchase_receive(v_owner_id, p_entity_id, p_operation_id, p_payload, p_base_server_version);
    when 'inventory.validate' then
      if p_entity_type <> 'inventory_session' then raise exception using errcode = '22023', message = 'entity_type_invalid'; end if;
      v_response := public.apply_inventory_validation(v_owner_id, p_entity_id, p_operation_id, p_payload);
    when 'stock.adjust' then
      if p_entity_type <> 'product' then raise exception using errcode = '22023', message = 'entity_type_invalid'; end if;
      v_response := public.apply_stock_adjustment(v_owner_id, p_entity_id, p_operation_id, p_payload);
    when 'payment.record' then
      if p_entity_type <> 'payment' then raise exception using errcode = '22023', message = 'entity_type_invalid'; end if;
      v_response := public.apply_payment(v_owner_id, p_operation_id, p_payload);
    when 'sale.return' then
      if p_entity_type <> 'sale_return' then raise exception using errcode = '22023', message = 'entity_type_invalid'; end if;
      v_response := public.apply_sale_return(v_owner_id,
        (p_payload ->> 'sale_id')::uuid, p_entity_id, p_operation_id, p_payload);
    else
      raise exception using errcode = '22023', message = 'operation_type_unsupported';
  end case;

  v_status := v_response ->> 'status';
  v_server_version := nullif(v_response ->> 'server_version', '');
  insert into public.sync_receipts(owner_id, operation_id, entity_type, entity_id,
    operation_type, status, server_version, request, response)
  values (v_owner_id, p_operation_id, p_entity_type, p_entity_id,
    p_operation_type, v_status, v_server_version, v_request, v_response);
  perform public.write_audit_log(v_owner_id, 'sync.' || v_status, p_entity_type,
    p_entity_id, p_operation_id, pg_catalog.jsonb_build_object('operation_type', p_operation_type));
  return v_response;
end;
$$;

revoke execute on function public.next_document_number(uuid, text) from public, anon, authenticated;
revoke execute on function public.write_audit_log(uuid, text, text, uuid, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.apply_sale_post(uuid, uuid, uuid, jsonb, text) from public, anon, authenticated;
revoke execute on function public.apply_purchase_receive(uuid, uuid, uuid, jsonb, text) from public, anon, authenticated;
revoke execute on function public.apply_inventory_validation(uuid, uuid, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.apply_stock_adjustment(uuid, uuid, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.apply_payment(uuid, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.apply_sale_return(uuid, uuid, uuid, uuid, jsonb) from public, anon, authenticated;
revoke execute on function public.apply_sync_operation(uuid, text, uuid, text, jsonb, text, timestamptz) from public, anon;
grant execute on function public.apply_sync_operation(uuid, text, uuid, text, jsonb, text, timestamptz) to authenticated;
