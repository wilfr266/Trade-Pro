-- Script d'audit administrateur (supabase/admin/audit_remote.sql) : conforme
-- après les 4 migrations, et sensible aux anomalies. Il ne modifie rien.

\ir ../admin/audit_remote.sql

do $$
declare v_failures text;
begin
  select string_agg(domaine || ' / ' || controle || ' : ' || detail, ' | ') into v_failures
  from pg_temp.audit_shop() where statut = 'ÉCHEC';
  perform test.eq(v_failures, null::text, 'aucun ÉCHEC après les migrations');
  perform test.eq((select count(*) from pg_temp.audit_shop()) >= 20, true, 'contrôles exécutés');
end;
$$;

-- Anomalies volontaires : détectées.
alter table public.expenses disable row level security;
grant select on public.customers to anon;
do $$
begin
  perform test.eq((select statut from pg_temp.audit_shop() where controle = 'RLS activée sur toutes les tables'),
    'ÉCHEC', 'RLS désactivée détectée');
  perform test.eq((select detail from pg_temp.audit_shop() where controle = 'Aucun accès anon aux tables et vues'),
    'customers', 'accès anon détecté');
end;
$$;
alter table public.expenses enable row level security;
revoke select on public.customers from anon;

-- Lecture seule : aucune table ni fonction permanente créée.
select test.eq((select count(*) from pg_proc where proname = 'audit_shop'
  and pronamespace <> pg_my_temp_schema()), 0::bigint, 'aucune fonction permanente');

select 'admin audit: OK' as result;
