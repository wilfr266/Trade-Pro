-- Tome 2 — alignement du schéma sur le besoin réel de la boutique.
-- Migration corrective : elle complète les migrations 20261117000100/200 sans
-- les réécrire. Aucune table existante n'est supprimée.
--
-- Contenu :
--   1. Sécurité : révocation TRUNCATE/REFERENCES/TRIGGER et accès anon.
--   2. Paramètres, séquences, unité facultative.
--   3. Variantes (tailles) et stock par variante.
--   4. Commandes, dépenses, liens paiements/commandes.
--   5. Moteur de mouvements de stock et RPC métier.
--   6. Vues de stock, commandes, créances et synthèses financières.
--   7. Droits.

-- ---------------------------------------------------------------------------
-- 1. Sécurité préalable
-- ---------------------------------------------------------------------------

-- Supabase accorde par défaut ALL sur les nouvelles tables à anon et
-- authenticated. TRUNCATE contourne la RLS : il doit être retiré.
revoke truncate, references, trigger on all tables in schema public from anon, authenticated;
revoke all on all tables in schema public from anon;

-- ---------------------------------------------------------------------------
-- 2. Paramètres, séquences, produits
-- ---------------------------------------------------------------------------

alter table public.business_settings
  add column payment_reminder_days smallint not null default 7
    check (payment_reminder_days between 0 and 365);

alter table public.document_sequences
  drop constraint document_sequences_document_type_check;
alter table public.document_sequences
  add constraint document_sequences_document_type_check
  check (document_type in ('sale', 'purchase', 'inventory', 'sale_return', 'order'));

-- L'unité n'est plus imposée à la création rapide d'un produit.
alter table public.products alter column unit_id drop not null;

-- ---------------------------------------------------------------------------
-- 3. Variantes et stock par variante
-- ---------------------------------------------------------------------------

create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  product_id uuid not null,
  label text not null default 'Standard' check (length(btrim(label)) between 1 and 60),
  is_default boolean not null default false,
  sku text,
  barcode text,
  selling_price numeric(18,2) check (selling_price is null or selling_price >= 0),
  purchase_price numeric(18,2) check (purchase_price is null or purchase_price >= 0),
  minimum_stock numeric(18,3) check (minimum_stock is null or minimum_stock >= 0),
  sort_order smallint not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id),
  unique (owner_id, product_id, id),
  foreign key (owner_id, product_id) references public.products(owner_id, id) on delete restrict
);

create unique index product_variants_owner_product_label_uq
  on public.product_variants(owner_id, product_id, lower(label));
create unique index product_variants_one_default_uq
  on public.product_variants(owner_id, product_id) where is_default;
create unique index product_variants_owner_barcode_uq
  on public.product_variants(owner_id, barcode) where barcode is not null;
create index product_variants_owner_product_idx
  on public.product_variants(owner_id, product_id, sort_order);

create trigger product_variants_set_updated_at before update on public.product_variants
  for each row execute function public.set_updated_at();

-- Variante « Standard » pour chaque produit déjà présent.
insert into public.product_variants(owner_id, product_id, label, is_default)
select owner_id, id, 'Standard', true from public.products;

-- Le solde initial est désormais créé par variante.
drop trigger products_initialize_primary_balance on public.products;
drop function public.initialize_product_primary_balance();

alter table public.stock_balances add column variant_id uuid;
update public.stock_balances b set variant_id = v.id
from public.product_variants v
where v.owner_id = b.owner_id and v.product_id = b.product_id and v.is_default;
alter table public.stock_balances alter column variant_id set not null;
alter table public.stock_balances drop constraint stock_balances_pkey;
alter table public.stock_balances add primary key (owner_id, variant_id, location_id);
alter table public.stock_balances add constraint stock_balances_variant_fk
  foreign key (owner_id, product_id, variant_id)
  references public.product_variants(owner_id, product_id, id) on delete restrict;
create index stock_balances_owner_product_idx on public.stock_balances(owner_id, product_id);

create or replace function public.initialize_variant_balance()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_location_id uuid;
begin
  select id into v_location_id from public.stock_locations
  where owner_id = new.owner_id and is_primary;
  if v_location_id is null then
    raise exception using errcode = '23514', message = 'primary_location_required';
  end if;
  insert into public.stock_balances(owner_id, product_id, variant_id, location_id)
  values (new.owner_id, new.product_id, new.id, v_location_id)
  on conflict (owner_id, variant_id, location_id) do nothing;
  return new;
end;
$$;

create trigger product_variants_initialize_balance
  after insert on public.product_variants
  for each row execute function public.initialize_variant_balance();

-- Lignes de documents et mouvements : rattachement à la variante.
alter table public.sale_items
  add column variant_id uuid,
  add column variant_label_snapshot text;
update public.sale_items i set variant_id = v.id, variant_label_snapshot = v.label
from public.product_variants v
where v.owner_id = i.owner_id and v.product_id = i.product_id and v.is_default;
alter table public.sale_items alter column variant_id set not null;
alter table public.sale_items add constraint sale_items_variant_fk
  foreign key (owner_id, product_id, variant_id)
  references public.product_variants(owner_id, product_id, id) on delete restrict;

alter table public.purchase_items
  add column variant_id uuid,
  add column variant_label_snapshot text;
update public.purchase_items i set variant_id = v.id, variant_label_snapshot = v.label
from public.product_variants v
where v.owner_id = i.owner_id and v.product_id = i.product_id and v.is_default;
alter table public.purchase_items alter column variant_id set not null;
alter table public.purchase_items add constraint purchase_items_variant_fk
  foreign key (owner_id, product_id, variant_id)
  references public.product_variants(owner_id, product_id, id) on delete restrict;

alter table public.sale_return_items add column variant_id uuid;
update public.sale_return_items r set variant_id = i.variant_id
from public.sale_items i
where i.owner_id = r.owner_id and i.id = r.sale_item_id;
alter table public.sale_return_items alter column variant_id set not null;

alter table public.stock_movements
  add column variant_id uuid,
  add column operation_id uuid,
  add column reference_label text;
update public.stock_movements m set variant_id = v.id
from public.product_variants v
where v.owner_id = m.owner_id and v.product_id = m.product_id and v.is_default;
alter table public.stock_movements alter column variant_id set not null;
alter table public.stock_movements add constraint stock_movements_variant_fk
  foreign key (owner_id, product_id, variant_id)
  references public.product_variants(owner_id, product_id, id) on delete restrict;
alter table public.stock_movements drop constraint stock_movements_movement_type_check;
alter table public.stock_movements add constraint stock_movements_movement_type_check
  check (movement_type in (
    'purchase_receipt', 'sale', 'customer_return', 'supplier_return', 'loss',
    'damage', 'internal_use', 'positive_adjustment', 'negative_adjustment',
    'opening_balance', 'sale_cancellation'
  ));
create index stock_movements_owner_variant_date_idx
  on public.stock_movements(owner_id, variant_id, occurred_at desc);
create index stock_movements_owner_created_idx
  on public.stock_movements(owner_id, created_at, id);

-- Pointage : lignes par variante, sans instantané automatique de tout le catalogue.
drop trigger inventory_sessions_snapshot_stock on public.inventory_sessions;
drop function public.snapshot_inventory_stock();

alter table public.inventory_items add column variant_id uuid;
update public.inventory_items i set variant_id = v.id
from public.product_variants v
where v.owner_id = i.owner_id and v.product_id = i.product_id and v.is_default;
alter table public.inventory_items alter column variant_id set not null;
alter table public.inventory_items
  drop constraint inventory_items_owner_id_session_id_product_id_key;
alter table public.inventory_items
  add constraint inventory_items_owner_session_variant_key unique (owner_id, session_id, variant_id);
alter table public.inventory_items add constraint inventory_items_variant_fk
  foreign key (owner_id, product_id, variant_id)
  references public.product_variants(owner_id, product_id, id) on delete restrict;

-- Entrées de marchandises : fournisseur libre et référence facultative.
alter table public.purchases
  add column supplier_name text,
  add column reference text;

-- ---------------------------------------------------------------------------
-- 4. Commandes, dépenses et paiements
-- ---------------------------------------------------------------------------

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  customer_id uuid not null,
  document_number text not null,
  status text not null default 'pending'
    check (status in ('pending', 'confirmed', 'ready', 'delivered', 'cancelled')),
  order_date timestamptz not null default now(),
  due_date date,
  subtotal numeric(18,2) not null default 0 check (subtotal >= 0),
  discount_amount numeric(18,2) not null default 0 check (discount_amount >= 0),
  total_amount numeric(18,2) not null default 0 check (total_amount >= 0),
  paid_amount numeric(18,2) not null default 0 check (paid_amount >= 0),
  balance_due numeric(18,2) not null default 0 check (balance_due >= 0),
  notes text,
  sale_id uuid,
  delivered_at timestamptz,
  cancelled_at timestamptz,
  cancel_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id),
  unique (owner_id, document_number),
  foreign key (owner_id, customer_id) references public.customers(owner_id, id) on delete restrict,
  check (status <> 'delivered' or (sale_id is not null and delivered_at is not null)),
  check (status <> 'cancelled' or cancelled_at is not null)
);

create index orders_owner_status_due_idx on public.orders(owner_id, status, due_date);
create index orders_owner_customer_idx on public.orders(owner_id, customer_id);
create trigger orders_set_updated_at before update on public.orders
  for each row execute function public.set_updated_at();

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null,
  order_id uuid not null,
  product_id uuid not null,
  variant_id uuid not null,
  product_name_snapshot text not null,
  variant_label_snapshot text,
  quantity numeric(18,3) not null check (quantity > 0),
  unit_price numeric(18,2) not null check (unit_price >= 0),
  line_total numeric(18,2) not null check (line_total >= 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id),
  foreign key (owner_id, order_id) references public.orders(owner_id, id) on delete restrict,
  foreign key (owner_id, product_id, variant_id)
    references public.product_variants(owner_id, product_id, id) on delete restrict
);

create index order_items_owner_order_idx on public.order_items(owner_id, order_id);
create trigger order_items_set_updated_at before update on public.order_items
  for each row execute function public.set_updated_at();

alter table public.sales
  add column order_id uuid,
  add column due_date date,
  add column cancel_reason text;
alter table public.sales add constraint sales_order_fk
  foreign key (owner_id, order_id) references public.orders(owner_id, id) on delete restrict;
-- Une commande ne produit au plus qu'une vente : aucune double sortie de stock.
create unique index sales_owner_order_uq on public.sales(owner_id, order_id) where order_id is not null;
alter table public.orders add constraint orders_sale_fk
  foreign key (owner_id, sale_id) references public.sales(owner_id, id) on delete restrict;

-- Une vente annulée n'a plus de reste à payer.
do $$
declare
  v_constraint record;
begin
  for v_constraint in
    select conname from pg_catalog.pg_constraint
    where conrelid = 'public.sales'::regclass and contype = 'c'
      and (pg_catalog.pg_get_constraintdef(oid) like '%balance_due = GREATEST%'
        or pg_catalog.pg_get_constraintdef(oid) like '%credit_balance = GREATEST%')
  loop
    execute pg_catalog.format('alter table public.sales drop constraint %I', v_constraint.conname);
  end loop;
end;
$$;
alter table public.sales add constraint sales_balance_due_formula_check check (
  case when status = 'cancelled' then balance_due = 0
  else balance_due = greatest(0, total_amount - returned_amount - paid_amount) end
);
alter table public.sales add constraint sales_credit_balance_formula_check check (
  case when status = 'cancelled' then credit_balance = 0
  else credit_balance = greatest(0, returned_amount + paid_amount - total_amount) end
);
create index sales_owner_customer_idx on public.sales(owner_id, customer_id, sale_date);

-- Paiements : avances de commande et date de modification pour le cache.
alter table public.payments
  add column order_id uuid,
  add column updated_at timestamptz not null default now();
alter table public.payments add constraint payments_order_fk
  foreign key (owner_id, order_id) references public.orders(owner_id, id) on delete restrict;
do $$
declare
  v_constraint record;
begin
  for v_constraint in
    select conname from pg_catalog.pg_constraint
    where conrelid = 'public.payments'::regclass and contype = 'c'
      and (pg_catalog.pg_get_constraintdef(oid) like '%purchase_id IS NULL%'
        or pg_catalog.pg_get_constraintdef(oid) like '%sale_return_id IS NOT NULL%')
  loop
    execute pg_catalog.format('alter table public.payments drop constraint %I', v_constraint.conname);
  end loop;
end;
$$;
alter table public.payments add constraint payments_document_check
  check ((purchase_id is not null) <> (sale_id is not null or order_id is not null));
alter table public.payments add constraint payments_refund_document_check
  check (payment_type <> 'refund' or sale_id is not null or order_id is not null);
alter table public.payments drop constraint payments_method_check;
alter table public.payments add constraint payments_method_check
  check (method in ('cash', 'wave', 'orange_money', 'mtn_money', 'moov_money', 'bank', 'deferred', 'other'));
create index payments_owner_order_idx on public.payments(owner_id, order_id) where order_id is not null;
create index payments_owner_paid_at_idx on public.payments(owner_id, paid_at);
create index payments_owner_updated_idx on public.payments(owner_id, updated_at, id);
create trigger payments_set_updated_at before update on public.payments
  for each row execute function public.set_updated_at();

create table public.expense_categories (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 120),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id)
);
create unique index expense_categories_owner_name_uq
  on public.expense_categories(owner_id, lower(name));
create trigger expense_categories_set_updated_at before update on public.expense_categories
  for each row execute function public.set_updated_at();

create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id) on delete cascade,
  category_id uuid not null,
  label text not null check (length(btrim(label)) between 1 and 240),
  amount numeric(18,2) not null check (amount > 0),
  expense_date date not null,
  payment_method text not null default 'cash'
    check (payment_method in ('cash', 'wave', 'orange_money', 'mtn_money', 'moov_money', 'bank', 'other')),
  reference text,
  notes text,
  status text not null default 'recorded' check (status in ('recorded', 'cancelled')),
  cancelled_at timestamptz,
  cancel_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, id),
  foreign key (owner_id, category_id) references public.expense_categories(owner_id, id) on delete restrict,
  check (status <> 'cancelled' or cancelled_at is not null)
);
create index expenses_owner_date_idx on public.expenses(owner_id, expense_date);
create trigger expenses_set_updated_at before update on public.expenses
  for each row execute function public.set_updated_at();

-- Valeurs par défaut du propriétaire (nouveaux comptes et comptes existants).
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
    (p_owner_id, 'purchase', 'ENT'),
    (p_owner_id, 'inventory', 'PTG'),
    (p_owner_id, 'sale_return', 'RET'),
    (p_owner_id, 'order', 'CMD')
  on conflict (owner_id, document_type) do nothing;

  insert into public.expense_categories(owner_id, name)
  values
    (p_owner_id, 'Transport'),
    (p_owner_id, 'Loyer'),
    (p_owner_id, 'Électricité'),
    (p_owner_id, 'Internet'),
    (p_owner_id, 'Salaires'),
    (p_owner_id, 'Emballages'),
    (p_owner_id, 'Entretien'),
    (p_owner_id, 'Autres')
  on conflict do nothing;
end;
$$;

select public.create_owner_defaults(id, email, display_name) from public.profiles;

-- ---------------------------------------------------------------------------
-- 5. Fonctions internes
-- ---------------------------------------------------------------------------

-- Les anciennes implémentations sont remplacées par des versions par variante.
drop function public.apply_sale_post(uuid, uuid, uuid, jsonb, text);
drop function public.apply_purchase_receive(uuid, uuid, uuid, jsonb, text);
drop function public.apply_inventory_validation(uuid, uuid, uuid, jsonb);
drop function public.apply_stock_adjustment(uuid, uuid, uuid, jsonb);
drop function public.apply_payment(uuid, uuid, jsonb);
drop function public.apply_sale_return(uuid, uuid, uuid, uuid, jsonb);

create or replace function public.shop_timezone()
returns text
language sql
stable
security invoker
set search_path = ''
as $$
  select coalesce(
    (select timezone from public.business_settings where owner_id = auth.uid()),
    'Africa/Abidjan'
  )
$$;

create or replace function public.shop_today()
returns date
language sql
stable
security invoker
set search_path = ''
as $$
  select (pg_catalog.now() at time zone public.shop_timezone())::date
$$;

create or replace function public.raise_conflict(p_code text)
returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '40001', message = p_code;
end;
$$;

create or replace function public.raise_rule(p_code text)
returns void
language plpgsql
set search_path = ''
as $$
begin
  raise exception using errcode = '23514', message = p_code;
end;
$$;

-- Contrôle de version optimiste : la version est le texte de updated_at.
create or replace function public.check_base_version(p_base text, p_current timestamptz)
returns void
language plpgsql
set search_path = ''
as $$
begin
  if p_base is not null and p_base <> p_current::text then
    perform public.raise_conflict('version_conflict');
  end if;
end;
$$;

create or replace function public.json_numeric(p_payload jsonb, p_key text)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select nullif(p_payload ->> p_key, '')::numeric
$$;

create or replace function public.json_uuid(p_payload jsonb, p_key text)
returns uuid
language sql
immutable
set search_path = ''
as $$
  select nullif(p_payload ->> p_key, '')::uuid
$$;

create or replace function public.json_text(p_payload jsonb, p_key text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(btrim(p_payload ->> p_key), '')
$$;

-- Variante désignée par variant_id, ou variante unique/par défaut d'un produit.
create or replace function public.resolve_variant(p_owner_id uuid, p_item jsonb)
returns public.product_variants
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_variant public.product_variants%rowtype;
  v_product_id uuid := public.json_uuid(p_item, 'product_id');
  v_count integer;
begin
  if public.json_uuid(p_item, 'variant_id') is not null then
    select * into v_variant from public.product_variants
    where owner_id = p_owner_id and id = public.json_uuid(p_item, 'variant_id');
  elsif v_product_id is not null then
    select * into v_variant from public.product_variants
    where owner_id = p_owner_id and product_id = v_product_id and is_default;
    if not found then
      select pg_catalog.count(*) into v_count from public.product_variants
      where owner_id = p_owner_id and product_id = v_product_id and is_active;
      if v_count = 1 then
        select * into v_variant from public.product_variants
        where owner_id = p_owner_id and product_id = v_product_id and is_active;
      elsif v_count > 1 then
        perform public.raise_rule('variant_required');
      end if;
    end if;
  else
    perform public.raise_rule('variant_required');
  end if;
  if v_variant.id is null then
    raise exception using errcode = '23503', message = 'variant_unavailable';
  end if;
  return v_variant;
end;
$$;

-- Point d'entrée unique de toute variation de stock. Verrouille le solde,
-- interdit le stock négatif (sauf paramètre explicite), applique le coût
-- moyen pondéré aux entrées et écrit un mouvement traçable et idempotent.
create or replace function public.post_stock_movement(
  p_owner_id uuid,
  p_variant_id uuid,
  p_movement_type text,
  p_quantity numeric,
  p_unit_cost numeric,
  p_reference_type text,
  p_reference_id uuid,
  p_idempotency_key text,
  p_operation_id uuid,
  p_notes text default null,
  p_occurred_at timestamptz default null,
  p_reference_label text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_variant public.product_variants%rowtype;
  v_product public.products%rowtype;
  v_balance public.stock_balances%rowtype;
  v_location_id uuid;
  v_sign integer;
  v_after numeric(18,3);
  v_cost numeric(18,2);
  v_new_average numeric(18,2);
  v_allow_negative boolean;
  v_movement_id uuid := gen_random_uuid();
  v_version bigint;
begin
  if p_quantity is null or p_quantity <= 0 then
    perform public.raise_rule('quantity_invalid');
  end if;
  v_sign := case
    when p_movement_type in ('purchase_receipt', 'customer_return', 'positive_adjustment',
                             'opening_balance', 'sale_cancellation') then 1
    when p_movement_type in ('sale', 'supplier_return', 'loss', 'damage', 'internal_use',
                             'negative_adjustment') then -1
  end;
  if v_sign is null then
    perform public.raise_rule('movement_type_invalid');
  end if;

  select * into v_variant from public.product_variants
  where owner_id = p_owner_id and id = p_variant_id;
  if not found then
    raise exception using errcode = '23503', message = 'variant_unavailable';
  end if;
  select * into v_product from public.products
  where owner_id = p_owner_id and id = v_variant.product_id;

  select id into v_location_id from public.stock_locations
  where owner_id = p_owner_id and is_primary;
  select * into v_balance from public.stock_balances
  where owner_id = p_owner_id and variant_id = p_variant_id and location_id = v_location_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'stock_balance_missing';
  end if;

  v_after := v_balance.quantity + v_sign * p_quantity;
  if v_sign < 0 then
    select allow_negative_stock into v_allow_negative from public.business_settings
    where owner_id = p_owner_id;
    if not coalesce(v_allow_negative, false) and v_after < 0 then
      perform public.raise_rule('insufficient_stock');
    end if;
  end if;

  if p_movement_type in ('purchase_receipt', 'opening_balance', 'customer_return', 'sale_cancellation') then
    v_cost := coalesce(p_unit_cost, v_variant.purchase_price, v_product.purchase_price, 0);
    if v_cost < 0 then
      perform public.raise_rule('unit_cost_invalid');
    end if;
    if v_balance.quantity <= 0 then
      v_new_average := v_cost;
    else
      v_new_average := pg_catalog.round(
        (v_balance.quantity * v_balance.average_cost + p_quantity * v_cost) / v_after, 2);
    end if;
  elsif p_movement_type = 'positive_adjustment' then
    v_cost := case when v_balance.average_cost > 0 then v_balance.average_cost
                   else coalesce(v_variant.purchase_price, v_product.purchase_price, 0) end;
    v_new_average := v_cost;
  else
    v_cost := v_balance.average_cost;
    v_new_average := v_balance.average_cost;
  end if;

  update public.stock_balances
  set quantity = v_after, average_cost = v_new_average,
      version = version + 1, updated_at = pg_catalog.now()
  where owner_id = p_owner_id and variant_id = p_variant_id and location_id = v_location_id
  returning version into v_version;

  insert into public.stock_movements(
    id, owner_id, product_id, variant_id, location_id, movement_type, quantity,
    unit_cost, total_cost, quantity_before, quantity_after, reference_type,
    reference_id, reference_label, idempotency_key, operation_id, notes, occurred_at
  ) values (
    v_movement_id, p_owner_id, v_variant.product_id, p_variant_id, v_location_id,
    p_movement_type, p_quantity, v_cost, pg_catalog.round(p_quantity * v_cost, 2),
    v_balance.quantity, v_after, p_reference_type, p_reference_id, p_reference_label,
    p_idempotency_key, p_operation_id, p_notes, coalesce(p_occurred_at, pg_catalog.now())
  );

  return pg_catalog.jsonb_build_object(
    'movement_id', v_movement_id,
    'variant_id', p_variant_id,
    'quantity_before', v_balance.quantity,
    'quantity_after', v_after,
    'unit_cost', v_cost,
    'average_cost', v_new_average,
    'stock_version', v_version
  );
end;
$$;

create or replace function public.insert_payment(
  p_owner_id uuid,
  p_payment_id uuid,
  p_sale_id uuid,
  p_order_id uuid,
  p_purchase_id uuid,
  p_payment_type text,
  p_amount numeric,
  p_method text,
  p_paid_at timestamptz,
  p_reference text,
  p_notes text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid := coalesce(p_payment_id, gen_random_uuid());
begin
  if p_amount is null or p_amount <= 0 then
    perform public.raise_rule('payment_amount_invalid');
  end if;
  insert into public.payments(
    id, owner_id, sale_id, order_id, purchase_id, payment_type, method, amount,
    currency_code, reference, notes, paid_at
  )
  select v_id, p_owner_id, p_sale_id, p_order_id, p_purchase_id, p_payment_type,
    coalesce(p_method, 'cash'), pg_catalog.round(p_amount, 2), s.currency_code,
    p_reference, p_notes, coalesce(p_paid_at, pg_catalog.now())
  from public.business_settings s where s.owner_id = p_owner_id;
  return v_id;
end;
$$;

create or replace function public.net_paid(p_owner_id uuid, p_sale_id uuid, p_order_id uuid)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(pg_catalog.sum(case when payment_type = 'refund' then -amount else amount end), 0)
  from public.payments
  where owner_id = p_owner_id and status = 'confirmed'
    and ((p_sale_id is not null and sale_id = p_sale_id)
      or (p_sale_id is null and order_id = p_order_id))
$$;

-- Projection transactionnelle des montants encaissés d'une vente.
create or replace function public.refresh_sale_balance(
  p_owner_id uuid,
  p_sale_id uuid,
  p_add_returned numeric default 0
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_paid numeric(18,2) := public.net_paid(p_owner_id, p_sale_id, null);
  v_updated_at timestamptz;
begin
  if v_paid < 0 then
    perform public.raise_rule('net_paid_negative');
  end if;
  update public.sales
  set returned_amount = returned_amount + p_add_returned,
      paid_amount = v_paid,
      balance_due = case when status = 'cancelled' then 0
        else greatest(0, total_amount - returned_amount - p_add_returned - v_paid) end,
      credit_balance = case when status = 'cancelled' then 0
        else greatest(0, returned_amount + p_add_returned + v_paid - total_amount) end,
      status = case
        when status in ('cancelled', 'draft') then status
        when total_amount - returned_amount - p_add_returned - v_paid <= 0 then 'paid'
        when v_paid = 0 then 'validated'
        else 'partially_paid' end,
      updated_at = pg_catalog.now()
  where owner_id = p_owner_id and id = p_sale_id
  returning updated_at into v_updated_at;
  return v_updated_at;
end;
$$;

create or replace function public.refresh_order_balance(p_owner_id uuid, p_order_id uuid)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_paid numeric(18,2) := public.net_paid(p_owner_id, null, p_order_id);
  v_updated_at timestamptz;
begin
  if v_paid < 0 then
    perform public.raise_rule('net_paid_negative');
  end if;
  update public.orders
  set paid_amount = v_paid,
      balance_due = case when status = 'cancelled' then 0 else greatest(0, total_amount - v_paid) end,
      updated_at = pg_catalog.now()
  where owner_id = p_owner_id and id = p_order_id
  returning updated_at into v_updated_at;
  return v_updated_at;
end;
$$;

-- Crée une vente validée, ses lignes et ses sorties de stock dans la même
-- transaction. Utilisée par sale.post et par order.deliver.
create or replace function public.create_validated_sale(
  p_owner_id uuid,
  p_sale_id uuid,
  p_operation_id uuid,
  p_customer_id uuid,
  p_sale_date timestamptz,
  p_due_date date,
  p_discount numeric,
  p_notes text,
  p_items jsonb,
  p_order_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item record;
  v_variant public.product_variants%rowtype;
  v_product public.products%rowtype;
  v_document_number text;
  v_item_id uuid;
  v_quantity numeric(18,3);
  v_price numeric(18,2);
  v_line_total numeric(18,2);
  v_subtotal numeric(18,2) := 0;
  v_cogs numeric(18,2) := 0;
  v_discount numeric(18,2) := coalesce(p_discount, 0);
  v_total numeric(18,2);
  v_movement jsonb;
  v_lines jsonb := '[]'::jsonb;
  v_sale_date timestamptz := coalesce(p_sale_date, pg_catalog.now());
begin
  if exists (select 1 from public.sales where owner_id = p_owner_id and id = p_sale_id) then
    perform public.raise_conflict('sale_already_exists');
  end if;
  if pg_catalog.jsonb_typeof(p_items) is distinct from 'array'
     or pg_catalog.jsonb_array_length(p_items) = 0 then
    perform public.raise_rule('sale_items_required');
  end if;
  if v_discount < 0 then
    perform public.raise_rule('discount_invalid');
  end if;
  if p_customer_id is not null and not exists (
    select 1 from public.customers where owner_id = p_owner_id and id = p_customer_id
  ) then
    raise exception using errcode = '23503', message = 'customer_unavailable';
  end if;

  v_document_number := public.next_document_number(p_owner_id, 'sale');
  insert into public.sales(owner_id, id, customer_id, document_number, sale_date,
    due_date, notes, order_id)
  values (p_owner_id, p_sale_id, p_customer_id, v_document_number, v_sale_date,
    p_due_date, p_notes, p_order_id);

  for v_item in select value from pg_catalog.jsonb_array_elements(p_items) loop
    v_variant := public.resolve_variant(p_owner_id, v_item.value);
    select * into v_product from public.products
    where owner_id = p_owner_id and id = v_variant.product_id;
    if not v_product.is_active or v_product.deleted_at is not null or not v_variant.is_active then
      raise exception using errcode = '23503', message = 'product_unavailable';
    end if;
    v_quantity := public.json_numeric(v_item.value, 'quantity');
    if v_quantity is null or v_quantity <= 0 then
      perform public.raise_rule('quantity_invalid');
    end if;
    v_price := coalesce(public.json_numeric(v_item.value, 'unit_price'),
      v_variant.selling_price, v_product.selling_price);
    if v_price < 0 then
      perform public.raise_rule('unit_price_invalid');
    end if;
    v_item_id := coalesce(public.json_uuid(v_item.value, 'id'), gen_random_uuid());
    v_line_total := pg_catalog.round(v_quantity * v_price, 2);

    v_movement := public.post_stock_movement(
      p_owner_id, v_variant.id, 'sale', v_quantity, null, 'sale', p_sale_id,
      p_operation_id::text || ':' || v_item_id::text, p_operation_id,
      null, v_sale_date, v_document_number
    );

    insert into public.sale_items(id, owner_id, sale_id, product_id, variant_id,
      product_name_snapshot, sku_snapshot, variant_label_snapshot, quantity,
      unit_price, unit_cost, line_total)
    values (v_item_id, p_owner_id, p_sale_id, v_product.id, v_variant.id,
      v_product.name, coalesce(v_variant.sku, v_product.sku), v_variant.label,
      v_quantity, v_price, (v_movement ->> 'unit_cost')::numeric, v_line_total);

    v_subtotal := v_subtotal + v_line_total;
    v_cogs := v_cogs + pg_catalog.round(v_quantity * (v_movement ->> 'unit_cost')::numeric, 2);
    v_lines := v_lines || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'sale_item_id', v_item_id, 'variant_id', v_variant.id, 'quantity', v_quantity,
      'unit_price', v_price, 'unit_cost', (v_movement ->> 'unit_cost')::numeric,
      'quantity_after', (v_movement ->> 'quantity_after')::numeric,
      'stock_version', (v_movement ->> 'stock_version')::bigint));
  end loop;

  if v_discount > v_subtotal then
    perform public.raise_rule('discount_exceeds_subtotal');
  end if;
  v_total := pg_catalog.round(v_subtotal - v_discount, 0);

  update public.sales
  set subtotal = v_subtotal, discount_amount = pg_catalog.round(v_discount, 0),
      total_amount = v_total, paid_amount = 0, balance_due = v_total,
      credit_balance = 0, status = 'validated', validated_at = pg_catalog.now()
  where owner_id = p_owner_id and id = p_sale_id;

  return pg_catalog.jsonb_build_object(
    'document_number', v_document_number, 'total_amount', v_total,
    'cost_of_goods_sold', v_cogs, 'lines', v_lines
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- 5bis. RPC métier (appelées uniquement par apply_sync_operation)
-- ---------------------------------------------------------------------------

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
    timezone = coalesce(public.json_text(p_payload, 'timezone'), timezone),
    allow_negative_stock = coalesce((p_payload ->> 'allow_negative_stock')::boolean, allow_negative_stock),
    default_low_stock_threshold = coalesce(public.json_numeric(p_payload, 'default_low_stock_threshold'), default_low_stock_threshold),
    payment_reminder_days = coalesce((p_payload ->> 'payment_reminder_days')::smallint, payment_reminder_days)
  where owner_id = p_owner_id
  returning * into v_settings;
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_settings.updated_at::text);
end;
$$;

create or replace function public.apply_category_upsert(p_owner_id uuid, p_id uuid, p_payload jsonb, p_base text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.product_categories%rowtype;
begin
  select * into v_row from public.product_categories where owner_id = p_owner_id and id = p_id for update;
  if found then
    perform public.check_base_version(p_base, v_row.updated_at);
    update public.product_categories set
      name = coalesce(public.json_text(p_payload, 'name'), name),
      description = case when p_payload ? 'description' then public.json_text(p_payload, 'description') else description end,
      is_active = coalesce((p_payload ->> 'is_active')::boolean, is_active)
    where owner_id = p_owner_id and id = p_id returning * into v_row;
  else
    if p_base is not null then perform public.raise_conflict('entity_missing'); end if;
    insert into public.product_categories(id, owner_id, name, description, is_active)
    values (p_id, p_owner_id, public.json_text(p_payload, 'name'),
      public.json_text(p_payload, 'description'), coalesce((p_payload ->> 'is_active')::boolean, true))
    returning * into v_row;
  end if;
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_row.updated_at::text);
end;
$$;

create or replace function public.apply_customer_upsert(p_owner_id uuid, p_id uuid, p_payload jsonb, p_base text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.customers%rowtype;
begin
  select * into v_row from public.customers where owner_id = p_owner_id and id = p_id for update;
  if found then
    perform public.check_base_version(p_base, v_row.updated_at);
    update public.customers set
      name = coalesce(public.json_text(p_payload, 'name'), name),
      phone = case when p_payload ? 'phone' then public.json_text(p_payload, 'phone') else phone end,
      email = case when p_payload ? 'email' then public.json_text(p_payload, 'email') else email end,
      address = case when p_payload ? 'address' then public.json_text(p_payload, 'address') else address end,
      locality = case when p_payload ? 'locality' then public.json_text(p_payload, 'locality') else locality end,
      notes = case when p_payload ? 'notes' then public.json_text(p_payload, 'notes') else notes end,
      is_active = coalesce((p_payload ->> 'is_active')::boolean, is_active)
    where owner_id = p_owner_id and id = p_id returning * into v_row;
  else
    if p_base is not null then perform public.raise_conflict('entity_missing'); end if;
    insert into public.customers(id, owner_id, name, phone, email, address, locality, notes)
    values (p_id, p_owner_id, public.json_text(p_payload, 'name'),
      public.json_text(p_payload, 'phone'), public.json_text(p_payload, 'email'),
      public.json_text(p_payload, 'address'), public.json_text(p_payload, 'locality'),
      public.json_text(p_payload, 'notes'))
    returning * into v_row;
  end if;
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_row.updated_at::text);
end;
$$;

create or replace function public.apply_expense_category_upsert(p_owner_id uuid, p_id uuid, p_payload jsonb, p_base text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.expense_categories%rowtype;
begin
  select * into v_row from public.expense_categories where owner_id = p_owner_id and id = p_id for update;
  if found then
    perform public.check_base_version(p_base, v_row.updated_at);
    update public.expense_categories set
      name = coalesce(public.json_text(p_payload, 'name'), name),
      is_active = coalesce((p_payload ->> 'is_active')::boolean, is_active)
    where owner_id = p_owner_id and id = p_id returning * into v_row;
  else
    if p_base is not null then perform public.raise_conflict('entity_missing'); end if;
    insert into public.expense_categories(id, owner_id, name)
    values (p_id, p_owner_id, public.json_text(p_payload, 'name'))
    returning * into v_row;
  end if;
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_row.updated_at::text);
end;
$$;

-- Produit + variantes (tailles) en une seule opération hors ligne.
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
      is_active = coalesce((p_payload ->> 'is_active')::boolean, is_active)
    where owner_id = p_owner_id and id = p_id;
  else
    if p_base is not null then perform public.raise_conflict('entity_missing'); end if;
    v_is_new := true;
    insert into public.products(id, owner_id, category_id, name, sku, barcode,
      description, image_path, purchase_price, selling_price, minimum_stock, is_active)
    values (p_id, p_owner_id, public.json_uuid(p_payload, 'category_id'),
      public.json_text(p_payload, 'name'), public.json_text(p_payload, 'sku'),
      public.json_text(p_payload, 'barcode'), public.json_text(p_payload, 'description'),
      public.json_text(p_payload, 'image_path'),
      coalesce(public.json_numeric(p_payload, 'purchase_price'), 0),
      coalesce(public.json_numeric(p_payload, 'selling_price'), 0),
      coalesce(public.json_numeric(p_payload, 'minimum_stock'), 0),
      coalesce((p_payload ->> 'is_active')::boolean, true));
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

-- Mouvement manuel : stock initial, ajustement, perte, casse, retours.
create or replace function public.apply_stock_movement(
  p_owner_id uuid,
  p_entity_type text,
  p_entity_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_type text := p_payload ->> 'movement_type';
  v_variant public.product_variants%rowtype;
  v_result jsonb;
begin
  if v_type not in ('opening_balance', 'positive_adjustment', 'negative_adjustment',
                    'loss', 'damage', 'internal_use', 'supplier_return', 'customer_return') then
    perform public.raise_rule('movement_type_invalid');
  end if;
  if p_entity_type = 'product' then
    v_variant := public.resolve_variant(p_owner_id, pg_catalog.jsonb_build_object('product_id', p_entity_id));
  else
    v_variant := public.resolve_variant(p_owner_id, pg_catalog.jsonb_build_object('variant_id', p_entity_id));
  end if;
  v_result := public.post_stock_movement(
    p_owner_id, v_variant.id, v_type, public.json_numeric(p_payload, 'quantity'),
    public.json_numeric(p_payload, 'unit_cost'), 'manual', p_operation_id,
    p_operation_id::text, p_operation_id, public.json_text(p_payload, 'notes'),
    (p_payload ->> 'occurred_at')::timestamptz, public.json_text(p_payload, 'reference')
  );
  perform public.write_audit_log(p_owner_id, 'stock.' || v_type, 'product_variant',
    v_variant.id, p_operation_id, pg_catalog.jsonb_build_object(
      'quantity', public.json_numeric(p_payload, 'quantity'),
      'quantity_after', v_result -> 'quantity_after'));
  return v_result || pg_catalog.jsonb_build_object('status', 'accepted',
    'server_version', (v_result ->> 'stock_version'));
end;
$$;

-- Entrée de marchandises (bon d'entrée) avec paiement facultatif.
create or replace function public.apply_stock_entry(
  p_owner_id uuid,
  p_purchase_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_item record;
  v_variant public.product_variants%rowtype;
  v_product public.products%rowtype;
  v_document_number text;
  v_item_id uuid;
  v_quantity numeric(18,3);
  v_cost numeric(18,2);
  v_line_total numeric(18,2);
  v_subtotal numeric(18,2) := 0;
  v_paid numeric(18,2) := coalesce(public.json_numeric(p_payload, 'paid_amount'), 0);
  v_date timestamptz := coalesce((p_payload ->> 'purchase_date')::timestamptz, pg_catalog.now());
  v_movement jsonb;
  v_updated_at timestamptz;
  v_lines jsonb := '[]'::jsonb;
begin
  if exists (select 1 from public.purchases where owner_id = p_owner_id and id = p_purchase_id) then
    perform public.raise_conflict('entry_already_exists');
  end if;
  if pg_catalog.jsonb_typeof(p_payload -> 'items') is distinct from 'array'
     or pg_catalog.jsonb_array_length(p_payload -> 'items') = 0 then
    perform public.raise_rule('entry_items_required');
  end if;

  v_document_number := public.next_document_number(p_owner_id, 'purchase');
  insert into public.purchases(owner_id, id, document_number, status, purchase_date,
    supplier_name, reference, notes)
  values (p_owner_id, p_purchase_id, v_document_number, 'recorded', v_date,
    public.json_text(p_payload, 'supplier_name'), public.json_text(p_payload, 'reference'),
    public.json_text(p_payload, 'notes'));

  for v_item in select value from pg_catalog.jsonb_array_elements(p_payload -> 'items') loop
    v_variant := public.resolve_variant(p_owner_id, v_item.value);
    select * into v_product from public.products where owner_id = p_owner_id and id = v_variant.product_id;
    v_quantity := public.json_numeric(v_item.value, 'quantity');
    v_cost := coalesce(public.json_numeric(v_item.value, 'unit_cost'),
      v_variant.purchase_price, v_product.purchase_price);
    if v_quantity is null or v_quantity <= 0 or v_cost is null or v_cost < 0 then
      perform public.raise_rule('entry_line_invalid');
    end if;
    v_item_id := coalesce(public.json_uuid(v_item.value, 'id'), gen_random_uuid());
    v_line_total := pg_catalog.round(v_quantity * v_cost, 2);
    insert into public.purchase_items(id, owner_id, purchase_id, product_id, variant_id,
      product_name_snapshot, sku_snapshot, variant_label_snapshot, quantity, unit_cost, line_total)
    values (v_item_id, p_owner_id, p_purchase_id, v_product.id, v_variant.id, v_product.name,
      coalesce(v_variant.sku, v_product.sku), v_variant.label, v_quantity, v_cost, v_line_total);
    v_movement := public.post_stock_movement(
      p_owner_id, v_variant.id, 'purchase_receipt', v_quantity, v_cost, 'purchase',
      p_purchase_id, p_operation_id::text || ':' || v_item_id::text, p_operation_id,
      public.json_text(p_payload, 'notes'), v_date, v_document_number);
    v_subtotal := v_subtotal + v_line_total;
    v_lines := v_lines || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'variant_id', v_variant.id, 'quantity', v_quantity,
      'quantity_after', (v_movement ->> 'quantity_after')::numeric,
      'average_cost', (v_movement ->> 'average_cost')::numeric));
  end loop;

  update public.purchases
  set subtotal = v_subtotal, total_amount = v_subtotal, paid_amount = 0,
      balance_due = v_subtotal, status = 'received', received_at = pg_catalog.now()
  where owner_id = p_owner_id and id = p_purchase_id;

  if v_paid > 0 then
    if v_paid > v_subtotal then
      perform public.raise_rule('payment_exceeds_balance');
    end if;
    perform public.insert_payment(p_owner_id, null, null, null, p_purchase_id, 'charge',
      v_paid, coalesce(public.json_text(p_payload, 'payment_method'), 'cash'), v_date,
      null, null);
    update public.purchases set paid_amount = v_paid, balance_due = total_amount - v_paid
    where owner_id = p_owner_id and id = p_purchase_id;
  end if;

  select updated_at into v_updated_at from public.purchases where owner_id = p_owner_id and id = p_purchase_id;
  perform public.write_audit_log(p_owner_id, 'stock.entry', 'purchase', p_purchase_id,
    p_operation_id, pg_catalog.jsonb_build_object('total_amount', v_subtotal, 'paid_amount', v_paid));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_updated_at::text,
    'document_number', v_document_number, 'total_amount', v_subtotal, 'lines', v_lines);
end;
$$;

-- Pointage : compare le stock théorique au stock compté et génère les
-- ajustements documentés. Pointage partiel autorisé (seules les lignes envoyées).
create or replace function public.apply_inventory_count(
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
  v_item record;
  v_variant public.product_variants%rowtype;
  v_balance public.stock_balances%rowtype;
  v_location_id uuid;
  v_document_number text;
  v_counted numeric(18,3);
  v_expected numeric(18,3);
  v_difference numeric(18,3);
  v_force boolean := coalesce((p_payload ->> 'force')::boolean, false);
  v_counted_at timestamptz := coalesce((p_payload ->> 'counted_at')::timestamptz, pg_catalog.now());
  v_updated_at timestamptz;
  v_lines jsonb := '[]'::jsonb;
begin
  if exists (select 1 from public.inventory_sessions where owner_id = p_owner_id and id = p_session_id) then
    perform public.raise_conflict('inventory_already_exists');
  end if;
  if pg_catalog.jsonb_typeof(p_payload -> 'items') is distinct from 'array'
     or pg_catalog.jsonb_array_length(p_payload -> 'items') = 0 then
    perform public.raise_rule('inventory_items_required');
  end if;
  select id into v_location_id from public.stock_locations where owner_id = p_owner_id and is_primary;
  v_document_number := public.next_document_number(p_owner_id, 'inventory');
  insert into public.inventory_sessions(owner_id, id, location_id, document_number, status, notes, started_at)
  values (p_owner_id, p_session_id, v_location_id, v_document_number, 'in_progress',
    public.json_text(p_payload, 'notes'), v_counted_at);

  for v_item in select value from pg_catalog.jsonb_array_elements(p_payload -> 'items') loop
    v_variant := public.resolve_variant(p_owner_id, v_item.value);
    v_counted := public.json_numeric(v_item.value, 'counted_quantity');
    if v_counted is null or v_counted < 0 then
      perform public.raise_rule('counted_quantity_invalid');
    end if;
    select * into v_balance from public.stock_balances
    where owner_id = p_owner_id and variant_id = v_variant.id and location_id = v_location_id
    for update;
    v_expected := public.json_numeric(v_item.value, 'expected_quantity');
    if v_expected is not null and v_expected <> v_balance.quantity and not v_force then
      perform public.raise_conflict('stock_changed_since_count');
    end if;
    v_difference := v_counted - v_balance.quantity;
    insert into public.inventory_items(owner_id, session_id, product_id, variant_id,
      expected_quantity, expected_version, counted_quantity, difference, counted_at, notes)
    values (p_owner_id, p_session_id, v_variant.product_id, v_variant.id, v_balance.quantity,
      v_balance.version, v_counted, v_difference, v_counted_at, public.json_text(v_item.value, 'notes'));
    if v_difference <> 0 then
      perform public.post_stock_movement(
        p_owner_id, v_variant.id,
        case when v_difference > 0 then 'positive_adjustment' else 'negative_adjustment' end,
        pg_catalog.abs(v_difference), null, 'inventory', p_session_id,
        p_operation_id::text || ':' || v_variant.id::text, p_operation_id,
        coalesce(public.json_text(v_item.value, 'notes'), 'Pointage ' || v_document_number),
        v_counted_at, v_document_number);
    end if;
    v_lines := v_lines || pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'variant_id', v_variant.id, 'expected_quantity', v_balance.quantity,
      'counted_quantity', v_counted, 'difference', v_difference));
  end loop;

  update public.inventory_sessions set status = 'validated', validated_at = pg_catalog.now()
  where owner_id = p_owner_id and id = p_session_id returning updated_at into v_updated_at;
  perform public.write_audit_log(p_owner_id, 'inventory.validated', 'inventory_session',
    p_session_id, p_operation_id, pg_catalog.jsonb_build_object('lines', pg_catalog.jsonb_array_length(v_lines)));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_updated_at::text,
    'document_number', v_document_number, 'lines', v_lines);
end;
$$;

-- Vente comptant ou à crédit, avec paiements facultatifs dans la même opération.
create or replace function public.apply_sale_post(
  p_owner_id uuid,
  p_sale_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
  v_payment record;
  v_sale public.sales%rowtype;
  v_updated_at timestamptz;
  v_sale_date timestamptz := coalesce((p_payload ->> 'sale_date')::timestamptz, pg_catalog.now());
begin
  v_result := public.create_validated_sale(
    p_owner_id, p_sale_id, p_operation_id, public.json_uuid(p_payload, 'customer_id'),
    v_sale_date, (p_payload ->> 'due_date')::date,
    public.json_numeric(p_payload, 'discount_amount'), public.json_text(p_payload, 'notes'),
    p_payload -> 'items', null);

  if pg_catalog.jsonb_typeof(p_payload -> 'payments') = 'array' then
    for v_payment in select value from pg_catalog.jsonb_array_elements(p_payload -> 'payments') loop
      perform public.insert_payment(p_owner_id, public.json_uuid(v_payment.value, 'id'),
        p_sale_id, null, null, 'charge', public.json_numeric(v_payment.value, 'amount'),
        public.json_text(v_payment.value, 'method'),
        coalesce((v_payment.value ->> 'paid_at')::timestamptz, v_sale_date),
        public.json_text(v_payment.value, 'reference'), null);
    end loop;
  end if;

  if public.net_paid(p_owner_id, p_sale_id, null) > (v_result ->> 'total_amount')::numeric then
    perform public.raise_rule('payment_exceeds_balance');
  end if;
  v_updated_at := public.refresh_sale_balance(p_owner_id, p_sale_id);
  select * into v_sale from public.sales where owner_id = p_owner_id and id = p_sale_id;
  if v_sale.balance_due > 0 and v_sale.customer_id is null then
    perform public.raise_rule('customer_required_for_credit');
  end if;

  perform public.write_audit_log(p_owner_id, 'sale.validated', 'sale', p_sale_id, p_operation_id,
    pg_catalog.jsonb_build_object('total_amount', v_sale.total_amount, 'paid_amount', v_sale.paid_amount));
  return v_result || pg_catalog.jsonb_build_object('status', 'accepted',
    'server_version', v_updated_at::text, 'paid_amount', v_sale.paid_amount,
    'balance_due', v_sale.balance_due, 'sale_status', v_sale.status);
end;
$$;

-- Annulation : réintègre les quantités non retournées au coût historique,
-- rembourse les montants encaissés et conserve l'historique.
create or replace function public.apply_sale_cancel(
  p_owner_id uuid,
  p_sale_id uuid,
  p_operation_id uuid,
  p_payload jsonb,
  p_base text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_sale public.sales%rowtype;
  v_item record;
  v_remaining numeric(18,3);
  v_net_paid numeric(18,2);
  v_updated_at timestamptz;
  v_at timestamptz := coalesce((p_payload ->> 'cancelled_at')::timestamptz, pg_catalog.now());
begin
  select * into v_sale from public.sales where owner_id = p_owner_id and id = p_sale_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'sale_unavailable';
  end if;
  if v_sale.status = 'cancelled' then
    perform public.raise_conflict('sale_already_cancelled');
  end if;
  perform public.check_base_version(p_base, v_sale.updated_at);

  for v_item in
    select si.*, coalesce((
      select pg_catalog.sum(ri.quantity) from public.sale_return_items ri
      join public.sale_returns r on r.owner_id = ri.owner_id and r.id = ri.sale_return_id
      where ri.owner_id = p_owner_id and ri.sale_item_id = si.id and r.status = 'validated'
    ), 0) as returned_quantity
    from public.sale_items si
    where si.owner_id = p_owner_id and si.sale_id = p_sale_id
    order by si.id
  loop
    v_remaining := v_item.quantity - v_item.returned_quantity;
    if v_remaining > 0 then
      perform public.post_stock_movement(
        p_owner_id, v_item.variant_id, 'sale_cancellation', v_remaining, v_item.unit_cost,
        'sale_cancellation', p_sale_id, p_operation_id::text || ':' || v_item.id::text,
        p_operation_id, public.json_text(p_payload, 'reason'), v_at, v_sale.document_number);
    end if;
  end loop;

  update public.sales
  set status = 'cancelled', cancelled_at = v_at, balance_due = 0,
      credit_balance = 0, cancel_reason = public.json_text(p_payload, 'reason')
  where owner_id = p_owner_id and id = p_sale_id;

  v_net_paid := public.net_paid(p_owner_id, p_sale_id, null);
  if v_net_paid > 0 then
    perform public.insert_payment(p_owner_id, null, p_sale_id, v_sale.order_id, null, 'refund',
      v_net_paid, coalesce(public.json_text(p_payload, 'refund_method'), 'cash'), v_at, null,
      'Remboursement annulation ' || v_sale.document_number);
  end if;
  v_updated_at := public.refresh_sale_balance(p_owner_id, p_sale_id);

  if v_sale.order_id is not null then
    update public.orders set status = 'cancelled', cancelled_at = v_at,
      cancel_reason = coalesce(public.json_text(p_payload, 'reason'), cancel_reason)
    where owner_id = p_owner_id and id = v_sale.order_id;
    perform public.refresh_order_balance(p_owner_id, v_sale.order_id);
  end if;

  perform public.write_audit_log(p_owner_id, 'sale.cancelled', 'sale', p_sale_id, p_operation_id,
    pg_catalog.jsonb_build_object('total_amount', v_sale.total_amount, 'refunded', v_net_paid));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_updated_at::text,
    'refunded_amount', v_net_paid);
end;
$$;

-- Retour client, avec remise en stock et remboursement facultatifs.
create or replace function public.apply_sale_return(
  p_owner_id uuid,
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
  v_sale_id uuid := public.json_uuid(p_payload, 'sale_id');
  v_sale public.sales%rowtype;
  v_sale_item public.sale_items%rowtype;
  v_item record;
  v_return_item_id uuid;
  v_document_number text;
  v_quantity numeric(18,3);
  v_prior numeric(18,3);
  v_requested numeric(18,3);
  v_line_total numeric(18,2);
  v_total numeric(18,2) := 0;
  v_refund numeric(18,2) := coalesce(public.json_numeric(p_payload, 'refund_amount'), 0);
  v_restock boolean := coalesce((p_payload ->> 'restock')::boolean, true);
  v_updated_at timestamptz;
  v_at timestamptz := coalesce((p_payload ->> 'returned_at')::timestamptz, pg_catalog.now());
begin
  select * into v_sale from public.sales
  where owner_id = p_owner_id and id = v_sale_id and status in ('validated', 'partially_paid', 'paid')
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'sale_unavailable_for_return';
  end if;
  if pg_catalog.jsonb_typeof(p_payload -> 'items') is distinct from 'array'
     or pg_catalog.jsonb_array_length(p_payload -> 'items') = 0 then
    perform public.raise_rule('return_items_required');
  end if;

  v_document_number := public.next_document_number(p_owner_id, 'sale_return');
  insert into public.sale_returns(owner_id, id, sale_id, document_number, restock, reason, status)
  values (p_owner_id, p_return_id, v_sale_id, v_document_number, v_restock,
    public.json_text(p_payload, 'reason'), 'draft');

  for v_item in select value from pg_catalog.jsonb_array_elements(p_payload -> 'items') loop
    v_quantity := public.json_numeric(v_item.value, 'quantity');
    if v_quantity is null or v_quantity <= 0 then
      perform public.raise_rule('return_quantity_invalid');
    end if;
    select * into v_sale_item from public.sale_items
    where owner_id = p_owner_id and sale_id = v_sale_id
      and id = public.json_uuid(v_item.value, 'sale_item_id');
    if not found then
      raise exception using errcode = '23503', message = 'sale_item_not_found';
    end if;
    select coalesce(pg_catalog.sum(ri.quantity), 0) into v_prior
    from public.sale_return_items ri
    join public.sale_returns r on r.owner_id = ri.owner_id and r.id = ri.sale_return_id
    where ri.owner_id = p_owner_id and ri.sale_item_id = v_sale_item.id and r.status = 'validated';
    select coalesce(pg_catalog.sum((e.value ->> 'quantity')::numeric), 0) into v_requested
    from pg_catalog.jsonb_array_elements(p_payload -> 'items') e(value)
    where (e.value ->> 'sale_item_id')::uuid = v_sale_item.id;
    if v_prior + v_requested > v_sale_item.quantity then
      perform public.raise_rule('return_exceeds_sold_quantity');
    end if;

    v_line_total := case when v_sale.subtotal = 0 then 0 else pg_catalog.round(
      v_sale_item.line_total * v_quantity / v_sale_item.quantity * v_sale.total_amount / v_sale.subtotal, 0) end;
    v_total := v_total + v_line_total;
    v_return_item_id := gen_random_uuid();
    insert into public.sale_return_items(id, owner_id, sale_return_id, sale_item_id,
      product_id, variant_id, quantity, unit_price, line_total)
    values (v_return_item_id, p_owner_id, p_return_id, v_sale_item.id, v_sale_item.product_id,
      v_sale_item.variant_id, v_quantity, v_sale_item.unit_price, v_line_total);
    if v_restock then
      perform public.post_stock_movement(
        p_owner_id, v_sale_item.variant_id, 'customer_return', v_quantity, v_sale_item.unit_cost,
        'sale_return', p_return_id, p_operation_id::text || ':' || v_return_item_id::text,
        p_operation_id, public.json_text(p_payload, 'reason'), v_at, v_document_number);
    end if;
  end loop;

  if v_refund < 0 or v_refund > v_total then
    perform public.raise_rule('refund_exceeds_return');
  end if;
  if v_refund > public.net_paid(p_owner_id, v_sale_id, null) then
    perform public.raise_rule('refund_exceeds_collected_amount');
  end if;
  if v_refund > 0 then
    perform public.insert_payment(p_owner_id, null, v_sale_id, null, null, 'refund', v_refund,
      coalesce(public.json_text(p_payload, 'refund_method'), 'cash'), v_at, null,
      'Remboursement retour ' || v_document_number);
    update public.payments set sale_return_id = p_return_id
    where owner_id = p_owner_id and sale_id = v_sale_id and payment_type = 'refund'
      and sale_return_id is null;
  end if;

  update public.sale_returns set total_amount = v_total, status = 'validated',
    validated_at = v_at
  where owner_id = p_owner_id and id = p_return_id;
  v_updated_at := public.refresh_sale_balance(p_owner_id, v_sale_id, v_total);
  perform public.write_audit_log(p_owner_id, 'sale.returned', 'sale_return', p_return_id,
    p_operation_id, pg_catalog.jsonb_build_object('restock', v_restock,
      'return_amount', v_total, 'refund_amount', v_refund));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_updated_at::text,
    'document_number', v_document_number, 'return_amount', v_total, 'refund_amount', v_refund);
end;
$$;

-- Paiement d'une vente, d'une commande (avance) ou d'une entrée.
create or replace function public.apply_payment(
  p_owner_id uuid,
  p_payment_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_type text := p_payload ->> 'document_type';
  v_document_id uuid := public.json_uuid(p_payload, 'document_id');
  v_amount numeric(18,2) := public.json_numeric(p_payload, 'amount');
  v_balance numeric(18,2);
  v_sale_id uuid;
  v_order_id uuid;
  v_updated_at timestamptz;
begin
  if v_type = 'sale' then
    select balance_due, id, order_id into v_balance, v_sale_id, v_order_id from public.sales
    where owner_id = p_owner_id and id = v_document_id
      and status in ('validated', 'partially_paid', 'paid') for update;
    if not found then raise exception using errcode = 'P0002', message = 'sale_unavailable'; end if;
  elsif v_type = 'order' then
    select balance_due, id, sale_id into v_balance, v_order_id, v_sale_id from public.orders
    where owner_id = p_owner_id and id = v_document_id
      and status in ('pending', 'confirmed', 'ready') for update;
    if not found then raise exception using errcode = 'P0002', message = 'order_unavailable'; end if;
  elsif v_type = 'purchase' then
    select balance_due into v_balance from public.purchases
    where owner_id = p_owner_id and id = v_document_id and status in ('recorded', 'received') for update;
    if not found then raise exception using errcode = 'P0002', message = 'purchase_unavailable'; end if;
  else
    perform public.raise_rule('payment_document_type_invalid');
  end if;
  if v_amount is null or v_amount <= 0 then
    perform public.raise_rule('payment_amount_invalid');
  end if;
  if v_amount > v_balance then
    perform public.raise_rule('payment_exceeds_balance');
  end if;

  perform public.insert_payment(p_owner_id, p_payment_id,
    v_sale_id, v_order_id, case when v_type = 'purchase' then v_document_id end, 'charge',
    v_amount, public.json_text(p_payload, 'method'), (p_payload ->> 'paid_at')::timestamptz,
    public.json_text(p_payload, 'reference'), public.json_text(p_payload, 'notes'));

  if v_type = 'purchase' then
    update public.purchases set
      paid_amount = paid_amount + v_amount, balance_due = balance_due - v_amount
    where owner_id = p_owner_id and id = v_document_id returning updated_at into v_updated_at;
  else
    if v_sale_id is not null then
      v_updated_at := public.refresh_sale_balance(p_owner_id, v_sale_id);
    end if;
    if v_order_id is not null then
      v_updated_at := coalesce(public.refresh_order_balance(p_owner_id, v_order_id), v_updated_at);
    end if;
  end if;
  perform public.write_audit_log(p_owner_id, 'payment.recorded', 'payment', p_payment_id,
    p_operation_id, pg_catalog.jsonb_build_object('document_type', v_type,
      'document_id', v_document_id, 'amount', v_amount));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_updated_at::text,
    'payment_id', p_payment_id);
end;
$$;

-- Règlement global d'un client : affecté aux ventes ouvertes les plus anciennes.
create or replace function public.apply_customer_payment(
  p_owner_id uuid,
  p_customer_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_amount numeric(18,2) := public.json_numeric(p_payload, 'amount');
  v_remaining numeric(18,2);
  v_total_due numeric(18,2);
  v_part numeric(18,2);
  v_sale record;
  v_allocations jsonb := '[]'::jsonb;
  v_customer public.customers%rowtype;
begin
  select * into v_customer from public.customers where owner_id = p_owner_id and id = p_customer_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'customer_unavailable';
  end if;
  if v_amount is null or v_amount <= 0 then
    perform public.raise_rule('payment_amount_invalid');
  end if;
  select coalesce(pg_catalog.sum(balance_due), 0) into v_total_due from public.sales
  where owner_id = p_owner_id and customer_id = p_customer_id
    and status in ('validated', 'partially_paid');
  if v_amount > v_total_due then
    perform public.raise_rule('payment_exceeds_customer_balance');
  end if;

  v_remaining := v_amount;
  for v_sale in
    select id, balance_due, order_id from public.sales
    where owner_id = p_owner_id and customer_id = p_customer_id
      and status in ('validated', 'partially_paid') and balance_due > 0
    order by sale_date, id
    for update
  loop
    exit when v_remaining <= 0;
    v_part := least(v_remaining, v_sale.balance_due);
    perform public.insert_payment(p_owner_id, null, v_sale.id, v_sale.order_id, null, 'charge',
      v_part, public.json_text(p_payload, 'method'), (p_payload ->> 'paid_at')::timestamptz,
      public.json_text(p_payload, 'reference'), public.json_text(p_payload, 'notes'));
    perform public.refresh_sale_balance(p_owner_id, v_sale.id);
    if v_sale.order_id is not null then
      perform public.refresh_order_balance(p_owner_id, v_sale.order_id);
    end if;
    v_remaining := v_remaining - v_part;
    v_allocations := v_allocations || pg_catalog.jsonb_build_array(
      pg_catalog.jsonb_build_object('sale_id', v_sale.id, 'amount', v_part));
  end loop;

  update public.customers set updated_at = pg_catalog.now()
  where owner_id = p_owner_id and id = p_customer_id returning * into v_customer;
  perform public.write_audit_log(p_owner_id, 'customer.payment', 'customer', p_customer_id,
    p_operation_id, pg_catalog.jsonb_build_object('amount', v_amount));
  return pg_catalog.jsonb_build_object('status', 'accepted',
    'server_version', v_customer.updated_at::text, 'allocations', v_allocations);
end;
$$;

-- Commande : création ou modification tant qu'elle n'est ni livrée ni annulée.
create or replace function public.apply_order_upsert(
  p_owner_id uuid,
  p_order_id uuid,
  p_operation_id uuid,
  p_payload jsonb,
  p_base text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
  v_item record;
  v_variant public.product_variants%rowtype;
  v_product public.products%rowtype;
  v_quantity numeric(18,3);
  v_price numeric(18,2);
  v_subtotal numeric(18,2) := 0;
  v_discount numeric(18,2);
  v_total numeric(18,2);
  v_status text := coalesce(public.json_text(p_payload, 'status'), 'pending');
  v_previous jsonb;
  v_updated_at timestamptz;
  v_is_new boolean;
begin
  select * into v_order from public.orders where owner_id = p_owner_id and id = p_order_id for update;
  v_is_new := not found;
  if v_is_new then
    if p_base is not null then perform public.raise_conflict('entity_missing'); end if;
    if v_status not in ('pending', 'confirmed') then
      perform public.raise_rule('order_status_invalid');
    end if;
    if public.json_uuid(p_payload, 'customer_id') is null then
      perform public.raise_rule('customer_required');
    end if;
    insert into public.orders(id, owner_id, customer_id, document_number, status,
      order_date, due_date, notes)
    values (p_order_id, p_owner_id, public.json_uuid(p_payload, 'customer_id'),
      public.next_document_number(p_owner_id, 'order'), v_status,
      coalesce((p_payload ->> 'order_date')::timestamptz, pg_catalog.now()),
      (p_payload ->> 'due_date')::date, public.json_text(p_payload, 'notes'))
    returning * into v_order;
  else
    if v_order.status in ('delivered', 'cancelled') then
      perform public.raise_conflict('order_closed');
    end if;
    perform public.check_base_version(p_base, v_order.updated_at);
    update public.orders set
      customer_id = coalesce(public.json_uuid(p_payload, 'customer_id'), customer_id),
      due_date = case when p_payload ? 'due_date' then (p_payload ->> 'due_date')::date else due_date end,
      notes = case when p_payload ? 'notes' then public.json_text(p_payload, 'notes') else notes end
    where owner_id = p_owner_id and id = p_order_id;
  end if;

  if pg_catalog.jsonb_typeof(p_payload -> 'items') = 'array' then
    if pg_catalog.jsonb_array_length(p_payload -> 'items') = 0 then
      perform public.raise_rule('order_items_required');
    end if;
    select coalesce(pg_catalog.jsonb_agg(pg_catalog.to_jsonb(i)), '[]'::jsonb) into v_previous
    from public.order_items i where i.owner_id = p_owner_id and i.order_id = p_order_id;
    -- Les lignes d'une commande ouverte sont remplacées ; l'ancien contenu est audité.
    delete from public.order_items where owner_id = p_owner_id and order_id = p_order_id;
    for v_item in select value from pg_catalog.jsonb_array_elements(p_payload -> 'items') loop
      v_variant := public.resolve_variant(p_owner_id, v_item.value);
      select * into v_product from public.products where owner_id = p_owner_id and id = v_variant.product_id;
      v_quantity := public.json_numeric(v_item.value, 'quantity');
      if v_quantity is null or v_quantity <= 0 then
        perform public.raise_rule('quantity_invalid');
      end if;
      v_price := coalesce(public.json_numeric(v_item.value, 'unit_price'),
        v_variant.selling_price, v_product.selling_price);
      insert into public.order_items(id, owner_id, order_id, product_id, variant_id,
        product_name_snapshot, variant_label_snapshot, quantity, unit_price, line_total)
      values (coalesce(public.json_uuid(v_item.value, 'id'), gen_random_uuid()), p_owner_id,
        p_order_id, v_product.id, v_variant.id, v_product.name, v_variant.label, v_quantity,
        v_price, pg_catalog.round(v_quantity * v_price, 2));
      v_subtotal := v_subtotal + pg_catalog.round(v_quantity * v_price, 2);
    end loop;
  elsif v_is_new then
    perform public.raise_rule('order_items_required');
  else
    v_subtotal := v_order.subtotal;
  end if;

  v_discount := coalesce(public.json_numeric(p_payload, 'discount_amount'), v_order.discount_amount, 0);
  if v_discount < 0 or v_discount > v_subtotal then
    perform public.raise_rule('discount_exceeds_subtotal');
  end if;
  v_total := pg_catalog.round(v_subtotal - v_discount, 0);
  if v_total < public.net_paid(p_owner_id, null, p_order_id) then
    perform public.raise_rule('order_total_below_paid');
  end if;
  update public.orders set subtotal = v_subtotal, discount_amount = pg_catalog.round(v_discount, 0),
    total_amount = v_total
  where owner_id = p_owner_id and id = p_order_id;

  if v_is_new and pg_catalog.jsonb_typeof(p_payload -> 'advance') = 'object'
     and coalesce(public.json_numeric(p_payload -> 'advance', 'amount'), 0) > 0 then
    if public.json_numeric(p_payload -> 'advance', 'amount') > v_total then
      perform public.raise_rule('payment_exceeds_balance');
    end if;
    perform public.insert_payment(p_owner_id, public.json_uuid(p_payload -> 'advance', 'id'),
      null, p_order_id, null, 'charge', public.json_numeric(p_payload -> 'advance', 'amount'),
      public.json_text(p_payload -> 'advance', 'method'),
      (p_payload -> 'advance' ->> 'paid_at')::timestamptz, null, 'Avance commande');
  end if;
  v_updated_at := public.refresh_order_balance(p_owner_id, p_order_id);

  perform public.write_audit_log(p_owner_id, case when v_is_new then 'order.created' else 'order.updated' end,
    'order', p_order_id, p_operation_id,
    pg_catalog.jsonb_build_object('total_amount', v_total, 'previous_items', v_previous));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_updated_at::text,
    'total_amount', v_total);
end;
$$;

create or replace function public.apply_order_status(
  p_owner_id uuid,
  p_order_id uuid,
  p_operation_id uuid,
  p_payload jsonb,
  p_base text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
  v_status text := p_payload ->> 'status';
begin
  if v_status not in ('pending', 'confirmed', 'ready') then
    perform public.raise_rule('order_status_invalid');
  end if;
  select * into v_order from public.orders where owner_id = p_owner_id and id = p_order_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'order_unavailable'; end if;
  if v_order.status in ('delivered', 'cancelled') then
    perform public.raise_conflict('order_closed');
  end if;
  perform public.check_base_version(p_base, v_order.updated_at);
  update public.orders set status = v_status where owner_id = p_owner_id and id = p_order_id
  returning * into v_order;
  perform public.write_audit_log(p_owner_id, 'order.status', 'order', p_order_id, p_operation_id,
    pg_catalog.jsonb_build_object('status', v_status));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_order.updated_at::text);
end;
$$;

-- Livraison : la SEULE étape qui sort le stock d'une commande. Elle crée une
-- vente unique (index sales_owner_order_uq) et y rattache les avances.
create or replace function public.apply_order_deliver(
  p_owner_id uuid,
  p_order_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
  v_sale_id uuid := coalesce(public.json_uuid(p_payload, 'sale_id'), gen_random_uuid());
  v_items jsonb;
  v_result jsonb;
  v_payment record;
  v_delivered_at timestamptz := coalesce((p_payload ->> 'delivered_at')::timestamptz, pg_catalog.now());
  v_sale public.sales%rowtype;
begin
  select * into v_order from public.orders where owner_id = p_owner_id and id = p_order_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'order_unavailable'; end if;
  if v_order.status = 'delivered' then
    perform public.raise_conflict('order_already_delivered');
  end if;
  if v_order.status = 'cancelled' then
    perform public.raise_conflict('order_cancelled');
  end if;

  select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'variant_id', variant_id, 'quantity', quantity, 'unit_price', unit_price) order by created_at, id)
  into v_items from public.order_items where owner_id = p_owner_id and order_id = p_order_id;

  v_result := public.create_validated_sale(
    p_owner_id, v_sale_id, p_operation_id, v_order.customer_id, v_delivered_at,
    (p_payload ->> 'due_date')::date, v_order.discount_amount,
    coalesce(v_order.notes, 'Commande ' || v_order.document_number), v_items, p_order_id);

  -- Les avances restent datées de leur encaissement réel.
  update public.payments set sale_id = v_sale_id
  where owner_id = p_owner_id and order_id = p_order_id;

  if pg_catalog.jsonb_typeof(p_payload -> 'payments') = 'array' then
    for v_payment in select value from pg_catalog.jsonb_array_elements(p_payload -> 'payments') loop
      perform public.insert_payment(p_owner_id, public.json_uuid(v_payment.value, 'id'),
        v_sale_id, p_order_id, null, 'charge', public.json_numeric(v_payment.value, 'amount'),
        public.json_text(v_payment.value, 'method'),
        coalesce((v_payment.value ->> 'paid_at')::timestamptz, v_delivered_at),
        public.json_text(v_payment.value, 'reference'), null);
    end loop;
  end if;
  if public.net_paid(p_owner_id, v_sale_id, null) > (v_result ->> 'total_amount')::numeric then
    perform public.raise_rule('payment_exceeds_balance');
  end if;
  perform public.refresh_sale_balance(p_owner_id, v_sale_id);

  update public.orders set status = 'delivered', delivered_at = v_delivered_at, sale_id = v_sale_id
  where owner_id = p_owner_id and id = p_order_id;
  perform public.refresh_order_balance(p_owner_id, p_order_id);
  select * into v_sale from public.sales where owner_id = p_owner_id and id = v_sale_id;
  select * into v_order from public.orders where owner_id = p_owner_id and id = p_order_id;

  perform public.write_audit_log(p_owner_id, 'order.delivered', 'order', p_order_id, p_operation_id,
    pg_catalog.jsonb_build_object('sale_id', v_sale_id, 'total_amount', v_sale.total_amount));
  return v_result || pg_catalog.jsonb_build_object('status', 'accepted',
    'server_version', v_order.updated_at::text, 'sale_id', v_sale_id,
    'paid_amount', v_sale.paid_amount, 'balance_due', v_sale.balance_due);
end;
$$;

create or replace function public.apply_order_cancel(
  p_owner_id uuid,
  p_order_id uuid,
  p_operation_id uuid,
  p_payload jsonb,
  p_base text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
  v_net_paid numeric(18,2);
  v_refund numeric(18,2);
  v_updated_at timestamptz;
  v_at timestamptz := coalesce((p_payload ->> 'cancelled_at')::timestamptz, pg_catalog.now());
begin
  select * into v_order from public.orders where owner_id = p_owner_id and id = p_order_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'order_unavailable'; end if;
  if v_order.status = 'delivered' then
    perform public.raise_conflict('order_already_delivered');
  end if;
  if v_order.status = 'cancelled' then
    perform public.raise_conflict('order_already_cancelled');
  end if;
  perform public.check_base_version(p_base, v_order.updated_at);
  v_net_paid := public.net_paid(p_owner_id, null, p_order_id);
  v_refund := coalesce(public.json_numeric(p_payload, 'refund_amount'), v_net_paid);
  if v_refund < 0 or v_refund > v_net_paid then
    perform public.raise_rule('refund_exceeds_collected_amount');
  end if;

  update public.orders set status = 'cancelled', cancelled_at = v_at,
    cancel_reason = public.json_text(p_payload, 'reason')
  where owner_id = p_owner_id and id = p_order_id;
  if v_refund > 0 then
    perform public.insert_payment(p_owner_id, null, null, p_order_id, null, 'refund', v_refund,
      coalesce(public.json_text(p_payload, 'refund_method'), 'cash'), v_at, null,
      'Remboursement avance ' || v_order.document_number);
  end if;
  v_updated_at := public.refresh_order_balance(p_owner_id, p_order_id);
  perform public.write_audit_log(p_owner_id, 'order.cancelled', 'order', p_order_id, p_operation_id,
    pg_catalog.jsonb_build_object('refund_amount', v_refund));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_updated_at::text,
    'refunded_amount', v_refund);
end;
$$;

create or replace function public.apply_expense_record(
  p_owner_id uuid,
  p_expense_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_category_id uuid := public.json_uuid(p_payload, 'category_id');
  v_row public.expenses%rowtype;
begin
  if exists (select 1 from public.expenses where owner_id = p_owner_id and id = p_expense_id) then
    perform public.raise_conflict('expense_already_exists');
  end if;
  if v_category_id is null then
    select id into v_category_id from public.expense_categories
    where owner_id = p_owner_id and lower(name) = 'autres';
  end if;
  insert into public.expenses(id, owner_id, category_id, label, amount, expense_date,
    payment_method, reference, notes)
  values (p_expense_id, p_owner_id, v_category_id, public.json_text(p_payload, 'label'),
    public.json_numeric(p_payload, 'amount'),
    coalesce((p_payload ->> 'expense_date')::date, public.shop_today()),
    coalesce(public.json_text(p_payload, 'payment_method'), 'cash'),
    public.json_text(p_payload, 'reference'), public.json_text(p_payload, 'notes'))
  returning * into v_row;
  perform public.write_audit_log(p_owner_id, 'expense.recorded', 'expense', p_expense_id,
    p_operation_id, pg_catalog.jsonb_build_object('amount', v_row.amount));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_row.updated_at::text);
end;
$$;

create or replace function public.apply_expense_cancel(
  p_owner_id uuid,
  p_expense_id uuid,
  p_operation_id uuid,
  p_payload jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.expenses%rowtype;
begin
  select * into v_row from public.expenses where owner_id = p_owner_id and id = p_expense_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'expense_unavailable'; end if;
  if v_row.status = 'cancelled' then
    perform public.raise_conflict('expense_already_cancelled');
  end if;
  update public.expenses set status = 'cancelled', cancelled_at = pg_catalog.now(),
    cancel_reason = public.json_text(p_payload, 'reason')
  where owner_id = p_owner_id and id = p_expense_id returning * into v_row;
  perform public.write_audit_log(p_owner_id, 'expense.cancelled', 'expense', p_expense_id,
    p_operation_id, pg_catalog.jsonb_build_object('amount', v_row.amount));
  return pg_catalog.jsonb_build_object('status', 'accepted', 'server_version', v_row.updated_at::text);
end;
$$;

create or replace function public.require_entity_type(p_actual text, p_expected text[])
returns void
language plpgsql
set search_path = ''
as $$
begin
  if not (p_actual = any(p_expected)) then
    raise exception using errcode = '22023', message = 'entity_type_invalid';
  end if;
end;
$$;

-- Point d'entrée unique et idempotent de toutes les écritures métier.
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

-- ---------------------------------------------------------------------------
-- 6. Vues et synthèses (security_invoker : la RLS de l'appelant s'applique)
-- ---------------------------------------------------------------------------

create view public.v_variant_stock with (security_invoker = true) as
select
  v.owner_id,
  v.id as variant_id,
  v.product_id,
  p.name as product_name,
  v.label as variant_label,
  p.category_id,
  p.image_path,
  coalesce(v.sku, p.sku) as sku,
  coalesce(v.barcode, p.barcode) as barcode,
  b.quantity,
  b.average_cost,
  coalesce(v.purchase_price, p.purchase_price) as purchase_price,
  coalesce(v.selling_price, p.selling_price) as selling_price,
  pg_catalog.round(b.quantity * b.average_cost, 2) as stock_value_at_cost,
  pg_catalog.round(b.quantity * coalesce(v.purchase_price, p.purchase_price), 2) as stock_value_at_purchase_price,
  pg_catalog.round(b.quantity * coalesce(v.selling_price, p.selling_price), 2) as potential_sales_value,
  coalesce(v.minimum_stock, 0) as minimum_stock,
  (v.minimum_stock is not null and b.quantity <= v.minimum_stock) as is_low_stock,
  (v.is_active and p.is_active and p.deleted_at is null) as is_active,
  b.version as stock_version,
  b.updated_at as stock_updated_at
from public.product_variants v
join public.products p on p.owner_id = v.owner_id and p.id = v.product_id
join public.stock_balances b on b.owner_id = v.owner_id and b.variant_id = v.id;

create view public.v_product_stock with (security_invoker = true) as
select
  p.owner_id,
  p.id as product_id,
  p.name,
  p.sku,
  p.category_id,
  p.image_path,
  p.purchase_price,
  p.selling_price,
  p.minimum_stock,
  (p.is_active and p.deleted_at is null) as is_active,
  pg_catalog.count(s.variant_id) as variants_count,
  coalesce(pg_catalog.sum(s.quantity), 0) as total_quantity,
  coalesce(pg_catalog.sum(s.stock_value_at_cost), 0) as stock_value_at_cost,
  coalesce(pg_catalog.sum(s.stock_value_at_purchase_price), 0) as stock_value_at_purchase_price,
  coalesce(pg_catalog.sum(s.potential_sales_value), 0) as potential_sales_value,
  (p.minimum_stock > 0 and coalesce(pg_catalog.sum(s.quantity), 0) <= p.minimum_stock)
    or coalesce(pg_catalog.bool_or(s.is_low_stock), false) as is_low_stock
from public.products p
left join public.v_variant_stock s on s.owner_id = p.owner_id and s.product_id = p.id
group by p.owner_id, p.id;

create view public.v_stock_valuation with (security_invoker = true) as
select
  owner_id,
  pg_catalog.count(*) filter (where quantity <> 0) as variants_in_stock,
  coalesce(pg_catalog.sum(quantity), 0) as total_quantity,
  coalesce(pg_catalog.sum(stock_value_at_cost), 0) as stock_value_at_cost,
  coalesce(pg_catalog.sum(stock_value_at_purchase_price), 0) as stock_value_at_purchase_price,
  coalesce(pg_catalog.sum(potential_sales_value), 0) as potential_sales_value,
  coalesce(pg_catalog.sum(potential_sales_value), 0) - coalesce(pg_catalog.sum(stock_value_at_cost), 0) as potential_margin
from public.v_variant_stock
where is_active
group by owner_id;

create view public.v_orders_board with (security_invoker = true) as
select
  o.*,
  c.name as customer_name,
  c.phone as customer_phone,
  case
    when o.status = 'delivered' then 'delivered'
    when o.status = 'cancelled' then 'cancelled'
    when o.due_date is null then 'upcoming'
    when o.due_date < public.shop_today() then 'late'
    when o.due_date = public.shop_today() then 'today'
    else 'upcoming'
  end as board_bucket
from public.orders o
join public.customers c on c.owner_id = o.owner_id and c.id = o.customer_id;

create view public.v_receivables with (security_invoker = true) as
select
  s.owner_id,
  s.id as sale_id,
  s.document_number,
  s.customer_id,
  c.name as customer_name,
  c.phone as customer_phone,
  s.sale_date,
  s.total_amount,
  s.paid_amount,
  s.balance_due,
  coalesce(s.due_date, (s.sale_date at time zone public.shop_timezone())::date
    + coalesce(bs.payment_reminder_days, 7)) as effective_due_date,
  coalesce(s.due_date, (s.sale_date at time zone public.shop_timezone())::date
    + coalesce(bs.payment_reminder_days, 7)) < public.shop_today() as is_overdue
from public.sales s
join public.customers c on c.owner_id = s.owner_id and c.id = s.customer_id
left join public.business_settings bs on bs.owner_id = s.owner_id
where s.status in ('validated', 'partially_paid') and s.balance_due > 0;

create view public.v_customer_balances with (security_invoker = true) as
select
  c.owner_id,
  c.id as customer_id,
  c.name,
  c.phone,
  coalesce(r.total_due, 0) as total_due,
  coalesce(r.overdue_amount, 0) as overdue_amount,
  coalesce(r.open_sales, 0) as open_sales,
  r.oldest_due_date,
  coalesce(o.advances_held, 0) as advances_held,
  coalesce(o.open_orders, 0) as open_orders,
  lp.last_payment_at
from public.customers c
left join lateral (
  select pg_catalog.sum(balance_due) as total_due,
    pg_catalog.sum(balance_due) filter (where is_overdue) as overdue_amount,
    pg_catalog.count(*) as open_sales,
    pg_catalog.min(effective_due_date) as oldest_due_date
  from public.v_receivables vr where vr.owner_id = c.owner_id and vr.customer_id = c.id
) r on true
left join lateral (
  select pg_catalog.sum(paid_amount) as advances_held, pg_catalog.count(*) as open_orders
  from public.orders od
  where od.owner_id = c.owner_id and od.customer_id = c.id
    and od.status in ('pending', 'confirmed', 'ready')
) o on true
left join lateral (
  select pg_catalog.max(p.paid_at) as last_payment_at
  from public.payments p
  join public.sales s on s.owner_id = p.owner_id and s.id = p.sale_id
  where p.owner_id = c.owner_id and s.customer_id = c.id and p.payment_type = 'charge'
) lp on true;

-- Synthèse financière d'une période (dates calendaires du fuseau de la boutique).
create or replace function public.financial_summary(p_from date, p_to date)
returns table (
  period_start date,
  period_end date,
  sales_count bigint,
  gross_sales numeric,
  discounts numeric,
  returns_amount numeric,
  revenue numeric,
  cost_of_goods_sold numeric,
  gross_profit numeric,
  expenses_total numeric,
  net_profit numeric,
  cash_in numeric,
  refunds_paid numeric,
  purchases_paid numeric,
  expenses_paid numeric,
  net_cash_flow numeric,
  unpaid_on_period_sales numeric,
  stock_entries_value numeric,
  stock_losses_value numeric
)
language sql
stable
security invoker
set search_path = ''
as $$
  with tz as (select public.shop_timezone() as name),
  s as (
    select sa.* from public.sales sa, tz
    where sa.owner_id = auth.uid()
      and sa.status in ('validated', 'partially_paid', 'paid')
      and (sa.sale_date at time zone tz.name)::date between p_from and p_to
  ),
  sales_agg as (
    select pg_catalog.count(*) as n,
      coalesce(pg_catalog.sum(subtotal), 0) as gross,
      coalesce(pg_catalog.sum(discount_amount), 0) as disc,
      coalesce(pg_catalog.sum(total_amount), 0) as total,
      coalesce(pg_catalog.sum(balance_due), 0) as unpaid
    from s
  ),
  cogs_agg as (
    select coalesce(pg_catalog.sum(pg_catalog.round(si.quantity * si.unit_cost, 2)), 0) as cost
    from public.sale_items si join s on s.owner_id = si.owner_id and s.id = si.sale_id
  ),
  r as (
    select sr.* from public.sale_returns sr
    join public.sales sa on sa.owner_id = sr.owner_id and sa.id = sr.sale_id, tz
    where sr.owner_id = auth.uid() and sr.status = 'validated' and sa.status <> 'cancelled'
      and (sr.validated_at at time zone tz.name)::date between p_from and p_to
  ),
  returns_agg as (
    select coalesce(pg_catalog.sum(r.total_amount), 0) as amount,
      coalesce((
        select pg_catalog.sum(pg_catalog.round(ri.quantity * si.unit_cost, 2))
        from public.sale_return_items ri
        join r rr on rr.owner_id = ri.owner_id and rr.id = ri.sale_return_id and rr.restock
        join public.sale_items si on si.owner_id = ri.owner_id and si.id = ri.sale_item_id
      ), 0) as cost
    from r
  ),
  expense_agg as (
    select coalesce(pg_catalog.sum(e.amount), 0) as amount
    from public.expenses e
    where e.owner_id = auth.uid() and e.status = 'recorded'
      and e.expense_date between p_from and p_to
  ),
  pay_agg as (
    select
      coalesce(pg_catalog.sum(p.amount) filter (where p.payment_type = 'charge' and p.purchase_id is null), 0) as cash_in,
      coalesce(pg_catalog.sum(p.amount) filter (where p.payment_type = 'refund'), 0) as refunds,
      coalesce(pg_catalog.sum(p.amount) filter (where p.payment_type = 'charge' and p.purchase_id is not null), 0) as purchases
    from public.payments p, tz
    where p.owner_id = auth.uid() and p.status = 'confirmed'
      and (p.paid_at at time zone tz.name)::date between p_from and p_to
  ),
  movement_agg as (
    select
      coalesce(pg_catalog.sum(m.total_cost) filter (where m.movement_type = 'purchase_receipt'), 0) as entries,
      coalesce(pg_catalog.sum(m.total_cost) filter (where m.movement_type in ('loss', 'damage', 'internal_use')), 0) as losses
    from public.stock_movements m, tz
    where m.owner_id = auth.uid()
      and (m.occurred_at at time zone tz.name)::date between p_from and p_to
  ),
  base as (
    select sales_agg.*, cogs_agg.cost - returns_agg.cost as net_cost,
      returns_agg.amount as returned, expense_agg.amount as expense_amount,
      pay_agg.cash_in, pay_agg.refunds, pay_agg.purchases,
      movement_agg.entries, movement_agg.losses
    from sales_agg, cogs_agg, returns_agg, expense_agg, pay_agg, movement_agg
  )
  select
    p_from, p_to, base.n, base.gross, base.disc, base.returned,
    base.total - base.returned,
    base.net_cost,
    base.total - base.returned - base.net_cost,
    base.expense_amount,
    base.total - base.returned - base.net_cost - base.expense_amount,
    base.cash_in, base.refunds, base.purchases, base.expense_amount,
    base.cash_in - base.refunds - base.purchases - base.expense_amount,
    base.unpaid, base.entries, base.losses
  from base
$$;

-- Détail jour par jour (366 jours au maximum).
create or replace function public.daily_financials(p_from date, p_to date)
returns table (
  period_start date,
  period_end date,
  sales_count bigint,
  gross_sales numeric,
  discounts numeric,
  returns_amount numeric,
  revenue numeric,
  cost_of_goods_sold numeric,
  gross_profit numeric,
  expenses_total numeric,
  net_profit numeric,
  cash_in numeric,
  refunds_paid numeric,
  purchases_paid numeric,
  expenses_paid numeric,
  net_cash_flow numeric,
  unpaid_on_period_sales numeric,
  stock_entries_value numeric,
  stock_losses_value numeric
)
language sql
stable
security invoker
set search_path = ''
as $$
  select f.* from pg_catalog.generate_series(p_from::timestamp, p_to::timestamp, interval '1 day') d(day),
    lateral public.financial_summary(d.day::date, d.day::date) f
  where p_to >= p_from and p_to - p_from <= 366
$$;

-- ---------------------------------------------------------------------------
-- 7. Droits
-- ---------------------------------------------------------------------------

-- RLS sur les nouvelles tables (lecture propriétaire ; écritures par RPC).
do $$
declare
  v_table text;
begin
  foreach v_table in array array['product_variants', 'orders', 'order_items', 'expense_categories', 'expenses'] loop
    execute pg_catalog.format('alter table public.%I enable row level security', v_table);
    execute pg_catalog.format(
      'create policy %I on public.%I for all to authenticated using (owner_id = (select auth.uid())) with check (owner_id = (select auth.uid()))',
      v_table || '_owner_policy', v_table);
    execute pg_catalog.format('revoke all on public.%I from anon, authenticated', v_table);
    execute pg_catalog.format('grant select on public.%I to authenticated', v_table);
  end loop;
end;
$$;

-- Écritures métier exclusivement via apply_sync_operation (transactionnel,
-- idempotent, traçable). Restent modifiables directement : paramètres,
-- catégories, clients, catégories de dépenses et profil.
revoke insert, update, delete on public.products, public.sales, public.sale_items,
  public.purchases, public.purchase_items, public.inventory_sessions,
  public.inventory_items, public.suppliers from authenticated;
grant insert, update on public.expense_categories to authenticated;

grant select on public.v_variant_stock, public.v_product_stock, public.v_stock_valuation,
  public.v_orders_board, public.v_receivables, public.v_customer_balances to authenticated;
revoke all on public.v_variant_stock, public.v_product_stock, public.v_stock_valuation,
  public.v_orders_board, public.v_receivables, public.v_customer_balances from anon;

-- Aucune fonction n'est exécutable par défaut ; seule la liste blanche l'est.
do $$
declare
  v_function record;
begin
  for v_function in
    select p.oid::regprocedure as signature
    from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
  loop
    execute pg_catalog.format('revoke execute on function %s from public, anon, authenticated', v_function.signature);
  end loop;
end;
$$;

grant execute on function public.apply_sync_operation(uuid, text, uuid, text, jsonb, text, timestamptz) to authenticated;
grant execute on function public.financial_summary(date, date) to authenticated;
grant execute on function public.daily_financials(date, date) to authenticated;
grant execute on function public.shop_timezone() to authenticated;
grant execute on function public.shop_today() to authenticated;
