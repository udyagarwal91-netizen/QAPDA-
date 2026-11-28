-- 0030 Fix: AI listing failed for a product with no SKUs or no colours (empty lists came back as JSON null). Additive.
create or replace function catalog.product_facts(product uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'org_id', p.org_id, 'name', p.name, 'category', p.category, 'brand', o.name,
    'colours', coalesce((select jsonb_agg(distinct k.colour) from catalog.skus k where k.product_id = p.id and k.colour is not null), '[]'::jsonb),
    'sizes', coalesce((select jsonb_agg(distinct k.size) from catalog.skus k where k.product_id = p.id and k.size is not null), '[]'::jsonb),
    'description', p.description)
    from catalog.products p join identity.organisations o on o.id = p.org_id where p.id = product
$$;
revoke execute on function catalog.product_facts(uuid) from public;
grant execute on function catalog.product_facts(uuid) to service_role;
