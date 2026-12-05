-- PowerSync — étape 1 : rôle de réplication (À EXÉCUTER MANUELLEMENT).
-- Hors de supabase/migrations : jamais appliqué par `supabase db push`.
-- Bloc unique et atomique : il réussit entièrement ou ne change rien.
--
-- • Rôle absent : il est créé avec LOGIN, REPLICATION, BYPASSRLS et rien de
--   plus, SANS mot de passe (aucune connexion possible tant que l'étape 1b,
--   documentée dans POWERSYNC.md, n'est pas faite). Ce script ne contient et
--   ne journalise donc jamais de mot de passe.
-- • Rôle existant : il n'est JAMAIS modifié. Ses attributs sont contrôlés ;
--   toute anomalie arrête le script avec la commande de correction exacte.
--
-- BYPASSRLS est exigé par la réplication PowerSync : l'isolation entre comptes
-- repose alors sur le filtre owner_id de CHAQUE requête des Sync Streams.

do $$
declare
  v_role pg_catalog.pg_roles%rowtype;
  v_problems text[] := array[]::text[];
  v_member_of text;
begin
  select * into v_role from pg_catalog.pg_roles where rolname = 'powersync_role';

  if not found then
    create role powersync_role with
      login replication bypassrls
      nosuperuser nocreatedb nocreaterole noinherit;
    raise notice 'powersync_role créé SANS mot de passe. Étape suivante : 1b (POWERSYNC.md).';
    return;
  end if;

  -- Attributs requis.
  if not v_role.rolcanlogin then
    v_problems := v_problems || 'LOGIN manquant : ALTER ROLE powersync_role LOGIN;'::text;
  end if;
  if not v_role.rolreplication then
    v_problems := v_problems || 'REPLICATION manquant : ALTER ROLE powersync_role REPLICATION;'::text;
  end if;
  if not v_role.rolbypassrls then
    v_problems := v_problems || 'BYPASSRLS manquant : ALTER ROLE powersync_role BYPASSRLS;'::text;
  end if;

  -- Droits excessifs.
  if v_role.rolsuper then
    v_problems := v_problems || 'SUPERUSER interdit : ALTER ROLE powersync_role NOSUPERUSER;'::text;
  end if;
  if v_role.rolcreaterole then
    v_problems := v_problems || 'CREATEROLE interdit : ALTER ROLE powersync_role NOCREATEROLE;'::text;
  end if;
  if v_role.rolcreatedb then
    v_problems := v_problems || 'CREATEDB interdit : ALTER ROLE powersync_role NOCREATEDB;'::text;
  end if;

  -- L'appartenance à un autre rôle lui transmettrait ses droits (écriture, RPC).
  select string_agg(granted.rolname, ', ' order by granted.rolname) into v_member_of
  from pg_catalog.pg_auth_members m
  join pg_catalog.pg_roles granted on granted.oid = m.roleid
  where m.member = v_role.oid;
  if v_member_of is not null then
    v_problems := v_problems || pg_catalog.format(
      'membre de %s : REVOKE %s FROM powersync_role;', v_member_of, v_member_of);
  end if;

  if v_role.rolvaliduntil is not null and v_role.rolvaliduntil < pg_catalog.now() then
    v_problems := v_problems ||
      'mot de passe expiré : ALTER ROLE powersync_role VALID UNTIL ''infinity''; puis étape 1b'::text;
  end if;

  if pg_catalog.cardinality(v_problems) > 0 then
    raise exception 'powersync_role existe mais n''est pas conforme (aucune modification faite) : %',
      pg_catalog.array_to_string(v_problems, ' | ');
  end if;

  -- Le mot de passe ne peut pas être contrôlé sans être exposé : la
  -- vérification se fait par « Test connection » dans le tableau de bord.
  raise notice 'powersync_role existe et ses attributs sont conformes (non modifié).';
end;
$$;
