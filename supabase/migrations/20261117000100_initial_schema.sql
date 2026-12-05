create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text,
  display_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.business_settings (
  id uuid not null default gen_random_uuid() unique,
  owner_id uuid primary key references public.profiles(id) on delete cascade,
  business_name text,
  contact_email text,
  phone text,
  address text,
  locality text,
  currency_code text not null default 'XOF' check (currency_code ~ '^[A-Z]{3}$'),
  locale text not null default 'fr-FR',
  timezone text not null default 'Africa/Abidjan',
  allow_negative_stock boolean not null default false,
  default_low_stock_threshold numeric(18,3) not null default 0
    check (default_low_stock_threshold >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.document_sequences (
  id uuid not null default gen_random_uuid() unique,
  owner_id uuid not null references public.profiles(id) on delete cascade,
  document_type text not null check (document_type in ('sale', 'purchase', 'inventory', 'sale_return')),
  prefix text not null,
  next_value bigint not null default 1 check (next_value > 0),
  padding smallint not null default 6 check (padding between 1 and 12),
  updated_at timestamptz not null default now(),
  primary key (owner_id, document_type)
);

create table public.product_categories (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  parent_id uuid,
  name text not null check (length(btrim(name)) between 1 and 120),
  description text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id),
  foreign key (owner_id, parent_id)
    references public.product_categories(owner_id, id) on delete restrict,
  check (parent_id is null or parent_id <> id)
);

create unique index product_categories_owner_name_uq
  on public.product_categories(owner_id, lower(name));

create table public.product_units (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 60),
  abbreviation text not null check (length(btrim(abbreviation)) between 1 and 12),
  decimal_places smallint not null default 0 check (decimal_places between 0 and 3),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id)
);

create unique index product_units_owner_name_uq
  on public.product_units(owner_id, lower(name));

create table public.stock_locations (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 120),
  address text,
  is_primary boolean not null default false,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id)
);

create unique index stock_locations_owner_name_uq
  on public.stock_locations(owner_id, lower(name));
create unique index stock_locations_one_primary_uq
  on public.stock_locations(owner_id) where is_primary;

create table public.products (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  category_id uuid,
  unit_id uuid not null,
  name text not null check (length(btrim(name)) between 1 and 240),
  sku text,
  barcode text,
  description text,
  purchase_price numeric(18,2) not null default 0 check (purchase_price >= 0),
  selling_price numeric(18,2) not null default 0 check (selling_price >= 0),
  average_cost numeric(18,2) not null default 0 check (average_cost >= 0),
  minimum_stock numeric(18,3) not null default 0 check (minimum_stock >= 0),
  image_path text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (owner_id, id),
  foreign key (owner_id, category_id)
    references public.product_categories(owner_id, id) on delete restrict,
  foreign key (owner_id, unit_id)
    references public.product_units(owner_id, id) on delete restrict
);

create unique index products_owner_sku_uq
  on public.products(owner_id, lower(sku)) where sku is not null and deleted_at is null;
create unique index products_owner_barcode_uq
  on public.products(owner_id, barcode) where barcode is not null and deleted_at is null;
create index products_owner_category_idx on public.products(owner_id, category_id);
create index products_owner_active_name_idx on public.products(owner_id, is_active, lower(name));

create table public.stock_balances (
  id uuid not null default gen_random_uuid() unique,
  owner_id uuid not null,
  product_id uuid not null,
  location_id uuid not null,
  quantity numeric(18,3) not null default 0,
  average_cost numeric(18,2) not null default 0 check (average_cost >= 0),
  version bigint not null default 1 check (version > 0),
  updated_at timestamptz not null default now(),
  primary key (owner_id, product_id, location_id),
  foreign key (owner_id, product_id) references public.products(owner_id, id) on delete restrict,
  foreign key (owner_id, location_id) references public.stock_locations(owner_id, id) on delete restrict
);

create index stock_balances_owner_location_idx
  on public.stock_balances(owner_id, location_id, product_id);

create or replace function public.initialize_product_primary_balance()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  primary_location_id uuid;
begin
  select id into primary_location_id
  from public.stock_locations
  where owner_id = new.owner_id and is_primary;

  if primary_location_id is null then
    raise exception using errcode = '23514', message = 'primary_location_required';
  end if;

  insert into public.stock_balances(owner_id, product_id, location_id, average_cost)
  values (new.owner_id, new.id, primary_location_id, new.average_cost)
  on conflict (owner_id, product_id, location_id) do nothing;
  return new;
end;
$$;

create trigger products_initialize_primary_balance
  after insert on public.products
  for each row execute function public.initialize_product_primary_balance();

create table public.suppliers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 240),
  phone text,
  email text,
  address text,
  locality text,
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (owner_id, id)
);

create index suppliers_owner_name_idx on public.suppliers(owner_id, lower(name));

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 240),
  phone text,
  email text,
  address text,
  locality text,
  notes text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  unique (owner_id, id)
);

create index customers_owner_name_idx on public.customers(owner_id, lower(name));

create table public.purchases (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  supplier_id uuid,
  document_number text not null,
  status text not null default 'draft'
    check (status in ('draft', 'recorded', 'received', 'cancelled')),
  purchase_date timestamptz not null default now(),
  subtotal numeric(18,2) not null default 0 check (subtotal >= 0),
  discount_amount numeric(18,2) not null default 0 check (discount_amount >= 0),
  total_amount numeric(18,2) not null default 0 check (total_amount >= 0),
  paid_amount numeric(18,2) not null default 0 check (paid_amount >= 0),
  balance_due numeric(18,2) not null default 0 check (balance_due >= 0),
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  received_at timestamptz,
  cancelled_at timestamptz,
  unique (owner_id, id),
  unique (owner_id, document_number),
  foreign key (owner_id, supplier_id) references public.suppliers(owner_id, id) on delete restrict,
  check (paid_amount <= total_amount),
  check (balance_due = total_amount - paid_amount)
);

create index purchases_owner_date_idx on public.purchases(owner_id, purchase_date desc);
create index purchases_owner_status_idx on public.purchases(owner_id, status, purchase_date desc);

create table public.purchase_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  purchase_id uuid not null,
  product_id uuid not null,
  product_name_snapshot text not null,
  sku_snapshot text,
  quantity numeric(18,3) not null check (quantity > 0),
  unit_cost numeric(18,2) not null check (unit_cost >= 0),
  line_total numeric(18,2) not null default 0 check (line_total >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id),
  foreign key (owner_id, purchase_id) references public.purchases(owner_id, id) on delete restrict,
  foreign key (owner_id, product_id) references public.products(owner_id, id) on delete restrict
);

create index purchase_items_owner_purchase_idx on public.purchase_items(owner_id, purchase_id);
create index purchase_items_owner_product_idx on public.purchase_items(owner_id, product_id);

create table public.sales (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  customer_id uuid,
  document_number text not null,
  status text not null default 'draft'
    check (status in ('draft', 'validated', 'partially_paid', 'paid', 'cancelled')),
  sale_date timestamptz not null default now(),
  subtotal numeric(18,2) not null default 0 check (subtotal >= 0),
  discount_amount numeric(18,2) not null default 0 check (discount_amount >= 0),
  total_amount numeric(18,2) not null default 0 check (total_amount >= 0),
  paid_amount numeric(18,2) not null default 0 check (paid_amount >= 0),
  returned_amount numeric(18,2) not null default 0 check (returned_amount >= 0),
  balance_due numeric(18,2) not null default 0,
  credit_balance numeric(18,2) not null default 0 check (credit_balance >= 0),
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  validated_at timestamptz,
  cancelled_at timestamptz,
  unique (owner_id, id),
  unique (owner_id, document_number),
  foreign key (owner_id, customer_id) references public.customers(owner_id, id) on delete restrict,
  check (paid_amount >= 0),
  check (balance_due = greatest(0, total_amount - returned_amount - paid_amount)),
  check (credit_balance = greatest(0, returned_amount + paid_amount - total_amount))
);

create index sales_owner_date_idx on public.sales(owner_id, sale_date desc);
create index sales_owner_status_idx on public.sales(owner_id, status, sale_date desc);

create table public.sale_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  sale_id uuid not null,
  product_id uuid not null,
  product_name_snapshot text not null,
  sku_snapshot text,
  quantity numeric(18,3) not null check (quantity > 0),
  unit_price numeric(18,2) not null check (unit_price >= 0),
  unit_cost numeric(18,2) not null check (unit_cost >= 0),
  line_total numeric(18,2) not null default 0 check (line_total >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id),
  foreign key (owner_id, sale_id) references public.sales(owner_id, id) on delete restrict,
  foreign key (owner_id, product_id) references public.products(owner_id, id) on delete restrict
);

create index sale_items_owner_sale_idx on public.sale_items(owner_id, sale_id);
create index sale_items_owner_product_idx on public.sale_items(owner_id, product_id);

create table public.sale_returns (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  sale_id uuid not null,
  document_number text not null,
  status text not null default 'draft' check (status in ('draft', 'validated', 'cancelled')),
  restock boolean not null default false,
  reason text,
  total_amount numeric(18,2) not null default 0 check (total_amount >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  validated_at timestamptz,
  unique (owner_id, id),
  unique (owner_id, document_number),
  foreign key (owner_id, sale_id) references public.sales(owner_id, id) on delete restrict
);

create index sale_returns_owner_sale_idx on public.sale_returns(owner_id, sale_id);

create table public.sale_return_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  sale_return_id uuid not null,
  sale_item_id uuid not null,
  product_id uuid not null,
  quantity numeric(18,3) not null check (quantity > 0),
  unit_price numeric(18,2) not null check (unit_price >= 0),
  line_total numeric(18,2) not null check (line_total >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (owner_id, sale_return_id) references public.sale_returns(owner_id, id) on delete restrict,
  foreign key (owner_id, sale_item_id) references public.sale_items(owner_id, id) on delete restrict,
  foreign key (owner_id, product_id) references public.products(owner_id, id) on delete restrict
);

create index sale_return_items_owner_return_idx on public.sale_return_items(owner_id, sale_return_id);

create table public.payments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  purchase_id uuid,
  sale_id uuid,
  sale_return_id uuid,
  payment_type text not null default 'charge' check (payment_type in ('charge', 'refund')),
  method text not null check (method in ('cash', 'wave', 'orange_money', 'mtn_money', 'deferred', 'other')),
  status text not null default 'confirmed' check (status in ('pending', 'confirmed', 'refunded', 'voided')),
  amount numeric(18,2) not null check (amount > 0),
  currency_code text not null default 'XOF' check (currency_code ~ '^[A-Z]{3}$'),
  reference text,
  reverses_payment_id uuid,
  notes text,
  paid_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (owner_id, id),
  foreign key (owner_id, purchase_id) references public.purchases(owner_id, id) on delete restrict,
  foreign key (owner_id, sale_id) references public.sales(owner_id, id) on delete restrict,
  foreign key (owner_id, sale_return_id) references public.sale_returns(owner_id, id) on delete restrict,
  foreign key (owner_id, reverses_payment_id) references public.payments(owner_id, id) on delete restrict,
  check ((purchase_id is null) <> (sale_id is null)),
  check (payment_type <> 'refund' or (sale_id is not null and sale_return_id is not null))
);

create index payments_owner_purchase_idx on public.payments(owner_id, purchase_id, paid_at desc)
  where purchase_id is not null;
create index payments_owner_sale_idx on public.payments(owner_id, sale_id, paid_at desc)
  where sale_id is not null;

create table public.stock_movements (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  product_id uuid not null,
  location_id uuid not null,
  movement_type text not null check (movement_type in (
    'purchase_receipt', 'sale', 'customer_return', 'supplier_return', 'loss',
    'damage', 'internal_use', 'positive_adjustment', 'negative_adjustment',
    'opening_balance'
  )),
  quantity numeric(18,3) not null check (quantity > 0),
  unit_cost numeric(18,2) not null default 0 check (unit_cost >= 0),
  total_cost numeric(18,2) not null default 0 check (total_cost >= 0),
  quantity_before numeric(18,3) not null,
  quantity_after numeric(18,3) not null,
  reference_type text not null,
  reference_id uuid,
  idempotency_key text not null,
  notes text,
  occurred_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (owner_id, id),
  unique (owner_id, idempotency_key),
  foreign key (owner_id, product_id) references public.products(owner_id, id) on delete restrict,
  foreign key (owner_id, location_id) references public.stock_locations(owner_id, id) on delete restrict
);

create index stock_movements_owner_product_date_idx
  on public.stock_movements(owner_id, product_id, occurred_at desc);
create index stock_movements_owner_reference_idx
  on public.stock_movements(owner_id, reference_type, reference_id);

create table public.inventory_sessions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  location_id uuid not null,
  document_number text not null,
  status text not null default 'draft' check (status in ('draft', 'in_progress', 'validated', 'cancelled')),
  started_at timestamptz not null default now(),
  validated_at timestamptz,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id),
  unique (owner_id, document_number),
  foreign key (owner_id, location_id) references public.stock_locations(owner_id, id) on delete restrict
);

create index inventory_sessions_owner_status_idx
  on public.inventory_sessions(owner_id, status, started_at desc);

create table public.inventory_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  session_id uuid not null,
  product_id uuid not null,
  expected_quantity numeric(18,3) not null,
  expected_version bigint not null,
  counted_quantity numeric(18,3),
  difference numeric(18,3),
  counted_at timestamptz,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, session_id, product_id),
  foreign key (owner_id, session_id) references public.inventory_sessions(owner_id, id) on delete restrict,
  foreign key (owner_id, product_id) references public.products(owner_id, id) on delete restrict
);

create index inventory_items_owner_product_idx on public.inventory_items(owner_id, product_id);

create or replace function public.snapshot_inventory_stock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.inventory_items(
    owner_id, session_id, product_id, expected_quantity, expected_version
  )
  select new.owner_id, new.id, p.id, coalesce(b.quantity, 0), coalesce(b.version, 0)
  from public.products p
  left join public.stock_balances b
    on b.owner_id = p.owner_id and b.product_id = p.id and b.location_id = new.location_id
  where p.owner_id = new.owner_id and p.is_active and p.deleted_at is null
  on conflict (owner_id, session_id, product_id) do nothing;
  return new;
end;
$$;

create trigger inventory_sessions_snapshot_stock
  after insert on public.inventory_sessions
  for each row execute function public.snapshot_inventory_stock();

create table public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  operation_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create index audit_logs_owner_date_idx on public.audit_logs(owner_id, created_at desc);
create index audit_logs_owner_entity_idx on public.audit_logs(owner_id, entity_type, entity_id);

create table public.sync_receipts (
  id uuid not null default gen_random_uuid() unique,
  owner_id uuid not null references public.profiles(id) on delete cascade,
  operation_id uuid not null,
  entity_type text not null,
  entity_id uuid not null,
  operation_type text not null,
  status text not null check (status in ('accepted', 'conflict')),
  server_version text,
  request jsonb not null,
  response jsonb not null,
  created_at timestamptz not null default now(),
  primary key (owner_id, operation_id)
);

create index sync_receipts_owner_created_idx on public.sync_receipts(owner_id, created_at desc);

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := pg_catalog.now();
  return new;
end;
$$;

create or replace function public.create_owner_defaults(p_owner_id uuid, p_email text, p_display_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles(id, email, display_name)
  values (p_owner_id, p_email, p_display_name)
  on conflict (id) do update
    set email = excluded.email,
        display_name = coalesce(public.profiles.display_name, excluded.display_name);

  insert into public.business_settings(owner_id) values (p_owner_id)
  on conflict (owner_id) do nothing;

  insert into public.stock_locations(owner_id, name, is_primary)
  values (p_owner_id, 'Emplacement principal', true)
  on conflict do nothing;

  insert into public.product_units(owner_id, name, abbreviation, decimal_places)
  values
    (p_owner_id, 'Pièce', 'pc', 0),
    (p_owner_id, 'Carton', 'ctn', 0),
    (p_owner_id, 'Paquet', 'paq', 0),
    (p_owner_id, 'Kilogramme', 'kg', 3),
    (p_owner_id, 'Gramme', 'g', 0),
    (p_owner_id, 'Litre', 'L', 3),
    (p_owner_id, 'Mètre', 'm', 3),
    (p_owner_id, 'Lot', 'lot', 0)
  on conflict do nothing;

  insert into public.document_sequences(owner_id, document_type, prefix)
  values
    (p_owner_id, 'sale', 'VTE'),
    (p_owner_id, 'purchase', 'ACH'),
    (p_owner_id, 'inventory', 'INV'),
    (p_owner_id, 'sale_return', 'RET')
  on conflict (owner_id, document_type) do nothing;
end;
$$;

create or replace function public.handle_new_auth_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform public.create_owner_defaults(
    new.id,
    new.email,
    nullif(new.raw_user_meta_data ->> 'full_name', '')
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_auth_user();

create trigger profiles_set_updated_at before update on public.profiles
  for each row execute function public.set_updated_at();

create trigger business_settings_set_updated_at before update on public.business_settings
  for each row execute function public.set_updated_at();

create trigger product_categories_set_updated_at before update on public.product_categories
  for each row execute function public.set_updated_at();

create trigger product_units_set_updated_at before update on public.product_units
  for each row execute function public.set_updated_at();

create trigger stock_locations_set_updated_at before update on public.stock_locations
  for each row execute function public.set_updated_at();

create trigger products_set_updated_at before update on public.products
  for each row execute function public.set_updated_at();

create trigger suppliers_set_updated_at before update on public.suppliers
  for each row execute function public.set_updated_at();

create trigger customers_set_updated_at before update on public.customers
  for each row execute function public.set_updated_at();

create trigger purchases_set_updated_at before update on public.purchases
  for each row execute function public.set_updated_at();

create trigger sales_set_updated_at before update on public.sales
  for each row execute function public.set_updated_at();

create trigger sale_returns_set_updated_at before update on public.sale_returns
  for each row execute function public.set_updated_at();

create trigger inventory_sessions_set_updated_at before update on public.inventory_sessions
  for each row execute function public.set_updated_at();

create trigger purchase_items_set_updated_at before update on public.purchase_items
  for each row execute function public.set_updated_at();

create trigger sale_items_set_updated_at before update on public.sale_items
  for each row execute function public.set_updated_at();

create trigger sale_return_items_set_updated_at before update on public.sale_return_items
  for each row execute function public.set_updated_at();

create trigger inventory_items_set_updated_at before update on public.inventory_items
  for each row execute function public.set_updated_at();

insert into public.profiles(id, email, display_name)
select id, email, nullif(raw_user_meta_data ->> 'full_name', '') from auth.users
on conflict (id) do nothing;

select public.create_owner_defaults(id, email, nullif(raw_user_meta_data ->> 'full_name', ''))
from auth.users;

alter table public.profiles enable row level security;

-- All owner-scoped tables use the same tenant boundary; sensitive writes are further restricted by grants.
do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'business_settings', 'document_sequences', 'product_categories', 'product_units',
    'stock_locations', 'products', 'stock_balances', 'suppliers', 'customers',
    'purchases', 'purchase_items', 'sales', 'sale_items', 'sale_returns',
    'sale_return_items', 'payments', 'stock_movements', 'inventory_sessions',
    'inventory_items', 'audit_logs', 'sync_receipts'
  ] loop
    execute pg_catalog.format('alter table public.%I enable row level security', table_name);
    execute pg_catalog.format(
      'create policy %I on public.%I for all to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()))',
      table_name || '_owner_policy', table_name
    );
    execute pg_catalog.format('grant select on public.%I to authenticated', table_name);
  end loop;
end;
$$;

revoke insert, update, delete on all tables in schema public from anon, authenticated;

drop policy purchase_items_owner_policy on public.purchase_items;
create policy purchase_items_select_own on public.purchase_items
  for select to authenticated using (owner_id = (select auth.uid()));
create policy purchase_items_insert_draft on public.purchase_items
  for insert to authenticated with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.purchases p
      where p.owner_id = (select auth.uid()) and p.id = purchase_id and p.status = 'draft'
    )
  );
create policy purchase_items_update_draft on public.purchase_items
  for update to authenticated using (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.purchases p
      where p.owner_id = (select auth.uid()) and p.id = purchase_id and p.status = 'draft'
    )
  ) with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.purchases p
      where p.owner_id = (select auth.uid()) and p.id = purchase_id and p.status = 'draft'
    )
  );

drop policy sale_items_owner_policy on public.sale_items;
create policy sale_items_select_own on public.sale_items
  for select to authenticated using (owner_id = (select auth.uid()));
create policy sale_items_insert_draft on public.sale_items
  for insert to authenticated with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.sales s
      where s.owner_id = (select auth.uid()) and s.id = sale_id and s.status = 'draft'
    )
  );
create policy sale_items_update_draft on public.sale_items
  for update to authenticated using (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.sales s
      where s.owner_id = (select auth.uid()) and s.id = sale_id and s.status = 'draft'
    )
  ) with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.sales s
      where s.owner_id = (select auth.uid()) and s.id = sale_id and s.status = 'draft'
    )
  );

drop policy inventory_items_owner_policy on public.inventory_items;
create policy inventory_items_select_own on public.inventory_items
  for select to authenticated using (owner_id = (select auth.uid()));
create policy inventory_items_insert_open_session on public.inventory_items
  for insert to authenticated with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.inventory_sessions i
      where i.owner_id = (select auth.uid()) and i.id = session_id
        and i.status in ('draft', 'in_progress')
    )
  );
create policy inventory_items_update_open_session on public.inventory_items
  for update to authenticated using (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.inventory_sessions i
      where i.owner_id = (select auth.uid()) and i.id = session_id
        and i.status in ('draft', 'in_progress')
    )
  ) with check (
    owner_id = (select auth.uid()) and exists (
      select 1 from public.inventory_sessions i
      where i.owner_id = (select auth.uid()) and i.id = session_id
        and i.status in ('draft', 'in_progress')
    )
  );

create policy profiles_select_own on public.profiles
  for select to authenticated using (id = (select auth.uid()));
create policy profiles_update_own on public.profiles
  for update to authenticated using (id = (select auth.uid()))
  with check (id = (select auth.uid()));
grant select on public.profiles to authenticated;
grant update (display_name) on public.profiles to authenticated;

-- Mutable setup and catalogue tables cannot be physically deleted through the client.
grant insert, update on public.business_settings to authenticated;
grant insert, update on public.product_categories to authenticated;
grant insert, update on public.product_units to authenticated;
grant insert (owner_id, name, address, is_active) on public.stock_locations to authenticated;
grant update (name, address, is_active) on public.stock_locations to authenticated;
grant insert, update on public.suppliers to authenticated;
grant insert, update on public.customers to authenticated;

grant insert (id, owner_id, category_id, unit_id, name, sku, barcode, description,
  purchase_price, selling_price, minimum_stock, image_path, is_active)
  on public.products to authenticated;
grant update (category_id, unit_id, name, sku, barcode, description,
  purchase_price, selling_price, minimum_stock, image_path, is_active, deleted_at)
  on public.products to authenticated;

-- Documents may be drafted directly; status and totals are server-owned.
grant insert (id, owner_id, supplier_id, document_number, purchase_date, discount_amount, notes)
  on public.purchases to authenticated;
grant update (supplier_id, purchase_date, discount_amount, notes)
  on public.purchases to authenticated;
grant insert (id, owner_id, customer_id, document_number, sale_date, discount_amount, notes)
  on public.sales to authenticated;
grant update (customer_id, sale_date, discount_amount, notes)
  on public.sales to authenticated;
grant insert (owner_id, purchase_id, product_id, product_name_snapshot, sku_snapshot, quantity, unit_cost)
  on public.purchase_items to authenticated;
grant update (quantity, unit_cost) on public.purchase_items to authenticated;
grant insert (owner_id, sale_id, product_id, product_name_snapshot, sku_snapshot, quantity, unit_price, unit_cost)
  on public.sale_items to authenticated;
grant update (quantity, unit_price) on public.sale_items to authenticated;
grant insert (owner_id, location_id, document_number, notes)
  on public.inventory_sessions to authenticated;
grant update (notes) on public.inventory_sessions to authenticated;
grant insert (owner_id, session_id, product_id, counted_quantity, notes)
  on public.inventory_items to authenticated;
grant update (counted_quantity, notes) on public.inventory_items to authenticated;

-- Ledger, projections, payments, audit entries, receipts and sequence counters are RPC-owned.
revoke insert, update, delete on public.stock_balances from anon, authenticated;
revoke insert, update, delete on public.stock_movements from anon, authenticated;
revoke insert, update, delete on public.payments from anon, authenticated;
revoke insert, update, delete on public.audit_logs from anon, authenticated;
revoke insert, update, delete on public.sync_receipts from anon, authenticated;
revoke insert, update, delete on public.document_sequences from anon, authenticated;
revoke execute on function public.set_updated_at() from public, anon, authenticated;
revoke execute on function public.create_owner_defaults(uuid, text, text) from public, anon, authenticated;
revoke execute on function public.handle_new_auth_user() from public, anon, authenticated;
revoke execute on function public.initialize_product_primary_balance() from public, anon, authenticated;
revoke delete on public.profiles, public.business_settings, public.product_categories,
  public.product_units, public.stock_locations, public.products, public.suppliers,
  public.customers, public.purchases, public.purchase_items, public.sales,
  public.sale_items, public.sale_returns, public.sale_return_items,
  public.inventory_sessions, public.inventory_items from anon, authenticated;

-- Backfill and create storage policies for private owner-scoped files.
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('business-files', 'business-files', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do update set public = false;

create policy business_files_read_own on storage.objects
  for select to authenticated
  using (bucket_id = 'business-files' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy business_files_insert_own on storage.objects
  for insert to authenticated
  with check (bucket_id = 'business-files' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy business_files_update_own on storage.objects
  for update to authenticated
  using (bucket_id = 'business-files' and (storage.foldername(name))[1] = (select auth.uid())::text)
  with check (bucket_id = 'business-files' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy business_files_delete_own on storage.objects
  for delete to authenticated
  using (bucket_id = 'business-files' and (storage.foldername(name))[1] = (select auth.uid())::text);
