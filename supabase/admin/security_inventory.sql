-- INVENTAIRE DE SÉCURITÉ EN LECTURE SEULE (Tome 7, isolation des commerçants).
-- Ne crée rien, ne modifie rien : uniquement des SELECT sur le catalogue.
-- À exécuter avec `supabase db query --remote --read-only -f` ou en local.
-- Une ligne par constat : (categorie, objet, constat).

with
owner_tables as (
  select c.oid, c.relname,
    exists (select 1 from pg_attribute a where a.attrelid = c.oid
            and a.attname = 'owner_id' and not a.attisdropped) as has_owner,
    c.relrowsecurity as rls, c.relforcerowsecurity as force_rls
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind = 'r'
),
policies as (
  select tablename, string_agg(
    policyname || '[' || cmd || ' ' || array_to_string(roles, ',') || '] using=' ||
    coalesce(qual, '-') || ' check=' || coalesce(with_check, '-'), ' || ' order by policyname) as list
  from pg_policies where schemaname = 'public' group by tablename
),
grants as (
  select table_name, string_agg(grantee || ':' || privilege_type, ',' order by grantee, privilege_type) as list
  from information_schema.role_table_grants
  where table_schema = 'public' and grantee in ('anon', 'authenticated', 'PUBLIC')
  group by table_name
),
fks as (
  select con.conname, src.relname as src, dst.relname as dst,
    (select array_agg(a.attname order by a.attname) from pg_attribute a
      where a.attrelid = con.conrelid and a.attnum = any(con.conkey)) as cols
  from pg_constraint con
  join pg_class src on src.oid = con.conrelid
  join pg_class dst on dst.oid = con.confrelid
  join pg_namespace n on n.oid = src.relnamespace
  where con.contype = 'f' and n.nspname = 'public'
),
funcs as (
  select p.oid, p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as sig,
    p.prosecdef, coalesce(array_to_string(p.proconfig, ' '), '') as config,
    has_function_privilege('anon', p.oid, 'execute') as anon_exec,
    has_function_privilege('authenticated', p.oid, 'execute') as auth_exec
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
)
select 'table' as categorie, t.relname as objet,
  'owner_id=' || t.has_owner || ' rls=' || t.rls || ' force=' || t.force_rls ||
  ' grants=' || coalesce(g.list, '-') || ' policies=' || coalesce(p.list, 'AUCUNE') as constat
from owner_tables t
left join policies p on p.tablename = t.relname
left join grants g on g.table_name = t.relname
union all
-- Clé étrangère entre deux tables à propriétaire SANS owner_id : risque de
-- rattacher une ligne à une ressource d'un autre commerçant.
select 'fk_sans_owner', f.src || ' -> ' || f.dst, f.conname || ' ' || array_to_string(f.cols, ',')
from fks f
join owner_tables s on s.relname = f.src and s.has_owner
join owner_tables d on d.relname = f.dst and d.has_owner
where not ('owner_id' = any(f.cols))
union all
select 'fonction', f.sig,
  'secdef=' || f.prosecdef || ' search_path=' ||
  case when f.config like '%search_path=%' then substring(f.config from 'search_path=[^ ]*') else 'NON FIXÉ' end ||
  ' anon=' || f.anon_exec || ' authenticated=' || f.auth_exec
from funcs f
union all
select 'vue', c.relname,
  'security_invoker=' || coalesce((select option_value from pg_options_to_table(c.reloptions)
    where option_name = 'security_invoker'), 'false') ||
  ' anon_select=' || has_table_privilege('anon', c.oid, 'select') ||
  ' auth_select=' || has_table_privilege('authenticated', c.oid, 'select')
from pg_class c join pg_namespace n on n.oid = c.relnamespace
where n.nspname = 'public' and c.relkind in ('v', 'm')
union all
select 'storage_bucket', b.id, 'public=' || b.public || ' file_size_limit=' || coalesce(b.file_size_limit::text, '-')
from storage.buckets b
union all
select 'storage_policy', p.policyname,
  '[' || p.cmd || ' ' || array_to_string(p.roles, ',') || '] using=' || coalesce(p.qual, '-') ||
  ' check=' || coalesce(p.with_check, '-')
from pg_policies p where p.schemaname = 'storage' and p.tablename = 'objects'
order by 1, 2;
