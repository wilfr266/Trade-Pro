-- Tome 4 — historique des commandes et contrôle des chemins de photos.
-- Migration additive : aucune table ni donnée existante n'est modifiée.

-- Historique des changements de statut d'une commande, lu depuis le journal
-- d'audit déjà alimenté par les RPC (création, modification, statut, livraison,
-- annulation). `actor_id` identifie le compte à l'origine de l'action.
create view public.v_order_events with (security_invoker = true) as
select
  l.id,
  l.owner_id,
  l.entity_id as order_id,
  l.action,
  l.actor_id,
  l.details ->> 'status' as status,
  nullif(l.details ->> 'refund_amount', '')::numeric as refund_amount,
  nullif(l.details ->> 'total_amount', '')::numeric as total_amount,
  l.created_at
from public.audit_logs l
where l.entity_type = 'order' and l.action like 'order.%';

revoke all on public.v_order_events from anon;
grant select on public.v_order_events to authenticated;

-- Une photo de produit est rangée dans le dossier du propriétaire :
-- `<owner_id>/products/<product_id>/<photo_id>.<ext>`. NOT VALID : la règle
-- s'applique aux nouvelles écritures sans revalider les lignes existantes.
alter table public.products
  add constraint products_image_path_owner_check
  check (image_path is null or image_path like owner_id::text || '/products/%')
  not valid;
