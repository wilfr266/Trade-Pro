alter table public.business_settings add column if not exists logo_url text;
alter table public.purchases add column if not exists dispatched_at timestamptz;
alter table public.purchases add column if not exists received_at timestamptz;
alter table public.purchases add column if not exists delivery_reference text;
alter table public.purchases add column if not exists invoice_reference text;

create or replace function public.apply_settings_update(p_owner_id uuid, p_payload jsonb, p_base text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_settings public.business_settings%rowtype;
begin
  select * into v_settings from public.business_settings where owner_id = p_owner_id for update;
  perform public.check_base_version(p_base, v_settings.updated_at);
  update public.business_settings set
    business_name = case when p_payload ? 'business_name' then public.json_text(p_payload, 'business_name') else business_name end,
    phone = case when p_payload ? 'phone' then public.json_text(p_payload, 'phone') else phone end,
    contact_email = case when p_payload ? 'contact_email' then public.json_text(p_payload, 'contact_email') else contact_email end,
    address = case when p_payload ? 'address' then public.json_text(p_payload, 'address') else address end,
    locality = case when p_payload ? 'locality' then public.json_text(p_payload, 'locality') else locality end,
    logo_url = case when p_payload ? 'logo_url' then public.json_text(p_payload, 'logo_url') else logo_url end,
    timezone = coalesce(public.json_text(p_payload, 'timezone'), timezone),
    allow_negative_stock = coalesce((p_payload ->> 'allow_negative_stock')::boolean, allow_negative_stock),
    default_low_stock_threshold = coalesce(public.json_numeric(p_payload, 'default_low_stock_threshold'), default_low_stock_threshold),
    payment_reminder_days = coalesce((p_payload ->> 'payment_reminder_days')::smallint, payment_reminder_days)
  where owner_id = p_owner_id
  returning * into v_settings;
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_settings.updated_at::text);
end;
$$;

create or replace function public.apply_supplier_upsert(
  p_owner_id uuid,
  p_supplier_id uuid,
  p_payload jsonb,
  p_operation_id uuid,
  p_base_server_version text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_supplier public.suppliers%rowtype;
begin
  select * into v_supplier
  from public.suppliers
  where owner_id = p_owner_id and id = p_supplier_id
  for update;

  if found and p_base_server_version is not null
     and p_base_server_version <> v_supplier.updated_at::text then
    raise exception using errcode = '40001', message = 'supplier_version_conflict';
  end if;

  insert into public.suppliers (
    id, owner_id, name, phone, email, address, locality, notes, is_active
  )
  values (
    p_supplier_id,
    p_owner_id,
    nullif(public.json_text(p_payload, 'name'), ''),
    public.json_text(p_payload, 'phone'),
    public.json_text(p_payload, 'email'),
    public.json_text(p_payload, 'address'),
    public.json_text(p_payload, 'locality'),
    public.json_text(p_payload, 'notes'),
    coalesce((p_payload ->> 'is_active')::boolean, true)
  )
  on conflict (owner_id, id) do update set
    name = excluded.name,
    phone = excluded.phone,
    email = excluded.email,
    address = excluded.address,
    locality = excluded.locality,
    notes = excluded.notes,
    is_active = excluded.is_active,
    updated_at = pg_catalog.now()
  returning * into v_supplier;

  if v_supplier.name is null then
    raise exception using errcode = '23514', message = 'supplier_name_required';
  end if;
  return pg_catalog.jsonb_build_object(
    'status', 'accepted',
    'operation_id', p_operation_id,
    'server_version', v_supplier.updated_at::text
  );
end;
$$;

create or replace function public.apply_supplier_delete(
  p_owner_id uuid,
  p_supplier_id uuid,
  p_operation_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_supplier public.suppliers%rowtype;
begin
  update public.suppliers
  set is_active = false,
      deleted_at = pg_catalog.now(),
      updated_at = pg_catalog.now()
  where owner_id = p_owner_id and id = p_supplier_id
  returning * into v_supplier;

  if not found then
    raise exception using errcode = 'P0002', message = 'supplier_not_found';
  end if;
  return pg_catalog.jsonb_build_object(
    'status', 'accepted',
    'operation_id', p_operation_id,
    'server_version', v_supplier.updated_at::text
  );
end;
$$;

revoke execute on function public.apply_supplier_upsert(uuid, uuid, jsonb, uuid, text) from public, anon;
revoke execute on function public.apply_supplier_delete(uuid, uuid, uuid) from public, anon;
grant execute on function public.apply_supplier_upsert(uuid, uuid, jsonb, uuid, text) to authenticated;
grant execute on function public.apply_supplier_delete(uuid, uuid, uuid) to authenticated;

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
  if p_operation_id is null or p_entity_id is null
     or pg_catalog.jsonb_typeof(p_payload) <> 'object' then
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
  select response, request into v_response, v_prior_request
  from public.sync_receipts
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
    when 'supplier.upsert' then
      if p_entity_type <> 'supplier' then raise exception using errcode = '22023', message = 'entity_type_invalid'; end if;
      v_response := public.apply_supplier_upsert(v_owner_id, p_entity_id, p_payload, p_operation_id, p_base_server_version);
    when 'supplier.delete' then
      if p_entity_type <> 'supplier' then raise exception using errcode = '22023', message = 'entity_type_invalid'; end if;
      v_response := public.apply_supplier_delete(v_owner_id, p_entity_id, p_operation_id);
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

revoke execute on function public.apply_sync_operation(uuid, text, uuid, text, jsonb, text, timestamptz) from public, anon;
grant execute on function public.apply_sync_operation(uuid, text, uuid, text, jsonb, text, timestamptz) to authenticated;
