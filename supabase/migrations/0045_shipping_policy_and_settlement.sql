-- Shipping policy for product child orders. This migration is append-only.
-- Province codes are strings so leading zeroes remain significant.
create or replace function public.shipping_for_region(p_subtotal numeric, p_province_code text)
returns numeric
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if p_subtotal is null or p_subtotal < 0
     or p_province_code is null
     or p_province_code not in ('01','04','08','11','12','14','15','19','20','22','24','25','31','33','37','38','40','42','44','46','48','51','52','56','66','68','75','79','80','82','86','91','92','96') then
    raise exception 'INVALID_ADDRESS: province_code is not valid';
  end if;
  if p_subtotal > 300000 then
    return 0;
  end if;
  if p_province_code in ('38','40','42','44','46','48','51','52','56','66','68') then
    return 20000;
  end if;
  return 30000;
end;
$$;

revoke all on function public.shipping_for_region(numeric, text) from public, anon, authenticated;
grant execute on function public.shipping_for_region(numeric, text) to service_role;

-- The old helper is retained for legacy callers. New checkout must use the regional helper.
create or replace function public.checkout(
  p_customer uuid,
  p_idempotency_key text,
  p_shipping_address jsonb,
  p_selected_cart_item_ids uuid[]
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_parent public.orders%rowtype;
  v_item record;
  v_partner uuid;
  v_avail int;
  v_reserved int;
  v_sub numeric;
  v_ship numeric;
  v_plat numeric;
  v_line numeric;
  v_price numeric;
  v_child uuid;
  v_agg jsonb;
  v_selected_count int;
  v_owned_selected_count int;
begin
  select * into v_parent from public.orders
   where customer_id = p_customer and idempotency_key = p_idempotency_key and order_level = 'PARENT';
  if found then
    return jsonb_build_object('order_id', v_parent.id, 'code', v_parent.code, 'status', v_parent.status, 'total', v_parent.total, 'duplicated', true);
  end if;

  if p_shipping_address is null or coalesce(p_shipping_address->>'receiver_name', '') = ''
     or coalesce(p_shipping_address->>'phone', '') = '' or coalesce(p_shipping_address->>'address', '') = '' then
    raise exception 'INVALID_ADDRESS';
  end if;
  if coalesce(cardinality(p_selected_cart_item_ids), 0) = 0 then raise exception 'EMPTY_CART_SELECTION'; end if;

  perform ci.id from public.cart_items ci join public.carts c on c.id = ci.cart_id
   where c.customer_id = p_customer and ci.id = any(p_selected_cart_item_ids) order by ci.id for update of ci;
  select cardinality(p_selected_cart_item_ids), count(*)::int into v_selected_count, v_owned_selected_count
   from public.cart_items ci join public.carts c on c.id = ci.cart_id
   where c.customer_id = p_customer and ci.id = any(p_selected_cart_item_ids);
  if v_owned_selected_count <> v_selected_count then raise exception 'INVALID_CART_SELECTION'; end if;

  for v_item in
    select ci.product_id, ci.variant_id, sum(ci.qty)::int as qty from public.cart_items ci join public.carts c on c.id = ci.cart_id
     where c.customer_id = p_customer and ci.id = any(p_selected_cart_item_ids)
     group by ci.product_id, ci.variant_id order by ci.product_id, ci.variant_id
  loop
    select p.partner_id, coalesce(pv.price, p.price) into v_partner, v_price from public.products p
      left join public.product_variants pv on pv.id = v_item.variant_id and pv.product_id = p.id
      where p.id = v_item.product_id and p.status = 'APPROVED' and (v_item.variant_id is null or pv.id is not null);
    if not found then raise exception 'PRODUCT_NOT_AVAILABLE:%', v_item.product_id; end if;
    if v_item.variant_id is null and exists (select 1 from public.product_variants pv where pv.product_id = v_item.product_id) then
      raise exception 'PRODUCT_VARIANT_REQUIRED:%', v_item.product_id;
    end if;
  end loop;

  for v_item in
    select ci.product_id, sum(ci.qty)::int as qty from public.cart_items ci join public.carts c on c.id = ci.cart_id
     where c.customer_id = p_customer and ci.id = any(p_selected_cart_item_ids) group by ci.product_id order by ci.product_id
  loop
    select available_qty, reserved_qty into v_avail, v_reserved from public.product_availability where product_id = v_item.product_id for update;
    if not found or v_avail - v_reserved < v_item.qty then
      raise exception 'INSUFFICIENT_SUPPLY:%', v_item.product_id;
    end if;
  end loop;

  insert into public.orders (code, customer_id, order_level, status, idempotency_key, shipping_address)
  values (public.gen_order_code(), p_customer, 'PARENT', 'PAYMENT_PENDING', p_idempotency_key, p_shipping_address) returning * into v_parent;

  for v_agg in
    select jsonb_build_object('partner', p.partner_id, 'items', jsonb_agg(jsonb_build_object(
      'product_id', q.product_id, 'variant_id', q.variant_id, 'variant_label', pv.label, 'qty', q.qty,
      'price', coalesce(pv.price, p.price), 'name', p.name, 'image', (select pi.url from public.product_images pi where pi.product_id = p.id order by pi.sort_order limit 1)
    ) order by q.product_id, q.variant_id))
    from (select ci.product_id, ci.variant_id, sum(ci.qty)::int qty from public.cart_items ci join public.carts c on c.id = ci.cart_id
      where c.customer_id = p_customer and ci.id = any(p_selected_cart_item_ids) group by ci.product_id, ci.variant_id) q
    join public.products p on p.id = q.product_id and p.status = 'APPROVED'
    left join public.product_variants pv on pv.id = q.variant_id and pv.product_id = p.id group by p.partner_id
  loop
    v_partner := (v_agg->>'partner')::uuid; v_sub := 0;
    insert into public.orders (code, customer_id, order_level, parent_order_id, partner_id, status)
      values (public.gen_order_code(), p_customer, 'CHILD', v_parent.id, v_partner, 'CREATED') returning id into v_child;
    for v_item in select value item from jsonb_array_elements(v_agg->'items') loop
      v_price := (v_item.item->>'price')::numeric; v_line := v_price * (v_item.item->>'qty')::int;
      insert into public.order_items (order_id, product_id, partner_id, product_name, product_image, unit_price, qty, line_total)
      values (v_child, (v_item.item->>'product_id')::uuid, v_partner,
        (v_item.item->>'name') || case when coalesce(v_item.item->>'variant_label','') = '' then '' else ' (' || (v_item.item->>'variant_label') || ')' end,
        v_item.item->>'image', v_price, (v_item.item->>'qty')::int, v_line);
      v_sub := v_sub + v_line;
    end loop;
    v_ship := public.shipping_for_region(v_sub, p_shipping_address->>'province_code');
    v_plat := round(v_sub * public.fee_for(v_partner, 'PLATFORM_RATE'), 0);
    update public.orders set subtotal = v_sub, shipping_fee = v_ship, platform_fee = v_plat, total = v_sub + v_ship where id = v_child;
    for v_item in select (item->>'product_id')::uuid product_id, sum((item->>'qty')::int)::int qty from jsonb_array_elements(v_agg->'items') items(item) group by (item->>'product_id')::uuid loop
      select available_qty into v_avail from public.product_availability where product_id = v_item.product_id for update;
      update public.product_availability set reserved_qty = reserved_qty + v_item.qty, version = version + 1, updated_at = now()
       where product_id = v_item.product_id and available_qty - reserved_qty >= v_item.qty;
      if not found then raise exception 'INSUFFICIENT_SUPPLY:%', v_item.product_id; end if;
      insert into public.product_availability_history (product_id, change_type, qty_before, qty_after, ref_type, ref_id, actor_id)
        values (v_item.product_id, 'RESERVE', v_avail, v_avail - v_item.qty, 'ORDER', v_child, p_customer);
    end loop;
  end loop;
  update public.orders parent set subtotal = totals.subtotal, shipping_fee = totals.shipping_fee, platform_fee = totals.platform_fee, total = totals.total
   from (select coalesce(sum(subtotal),0) subtotal, coalesce(sum(shipping_fee),0) shipping_fee, coalesce(sum(platform_fee),0) platform_fee, coalesce(sum(subtotal + shipping_fee),0) total from public.orders where parent_order_id = v_parent.id) totals
   where parent.id = v_parent.id;
  delete from public.cart_items ci using public.carts c where c.id = ci.cart_id and c.customer_id = p_customer and ci.id = any(p_selected_cart_item_ids);
  select * into v_parent from public.orders where id = v_parent.id;
  return jsonb_build_object('order_id', v_parent.id, 'code', v_parent.code, 'status', v_parent.status, 'total', v_parent.total, 'duplicated', false);
end;
$$;
revoke all on function public.checkout(uuid, text, jsonb, uuid[]) from public, anon, authenticated;
grant execute on function public.checkout(uuid, text, jsonb, uuid[]) to service_role;

alter table public.settlement_statements
  add column if not exists shipping_amount numeric(14,2) not null default 0,
  add column if not exists shipping_refund_amount numeric(14,2) not null default 0;

-- Preserve the old event contract and append shipping dimensions used by the new settlement generator.
alter view public.finance_recognition_events rename to finance_recognition_events_legacy;
create view public.finance_recognition_events as
select event.ref_type, event.ref_id, event.sale_id, event.partner_id, event.recognized_at,
  event.gross, event.refund, event.fee,
  case when event.ref_type = 'SUB_ORDER' then child.shipping_fee else 0 end as shipping,
  -- The current refund schema has no product/shipping allocation. Only a full,
  -- child-specific refund is unambiguous; partial/parent refunds remain product-only
  -- until an explicit allocation is recorded.
  case when event.ref_type = 'REFUND' and refund.amount >= child.total then child.shipping_fee else 0 end as shipping_refund
from public.finance_recognition_events_legacy event
left join public.orders child on event.ref_type in ('SUB_ORDER','REFUND') and child.id = event.sale_id
left join public.refunds refund on event.ref_type = 'REFUND' and refund.id = event.ref_id;
revoke all on public.finance_recognition_events from public, anon, authenticated;
grant select on public.finance_recognition_events to service_role;

create or replace function public.generate_settlement(p_partner uuid, p_start date, p_end date)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_statement public.settlement_statements%rowtype; v_start timestamptz := p_start::timestamp at time zone 'Asia/Ho_Chi_Minh'; v_end timestamptz := (p_end + 1)::timestamp at time zone 'Asia/Ho_Chi_Minh';
  v_gross numeric; v_refund numeric; v_shipping numeric; v_shipping_refund numeric; v_fee numeric; v_adjustments numeric; v_recoveries numeric := 0; v_carried numeric := 0; v_net numeric; v_recovery record; v_applied numeric;
begin
  if p_start is null or p_end is null or p_start <> date_trunc('month', p_start)::date or p_end <> (p_start + interval '1 month - 1 day')::date or not exists (select 1 from public.partner_profiles where user_id = p_partner) then raise exception 'VALIDATION: choose a valid partner and complete calendar month'; end if;
  perform pg_advisory_xact_lock(hashtextextended('settlement:' || p_partner::text, 0));
  insert into public.settlement_statements (partner_id, period_start, period_end) values (p_partner,p_start,p_end) on conflict (partner_id,period_start,period_end) do nothing;
  select * into strict v_statement from public.settlement_statements where partner_id=p_partner and period_start=p_start and period_end=p_end for update;
  if v_statement.status <> 'DRAFT' then return jsonb_build_object('statement_id',v_statement.id,'exists',true); end if;
  delete from public.settlement_items where statement_id=v_statement.id;
  with period_events as materialized (select event.* from public.finance_recognition_events event where event.partner_id=p_partner and event.recognized_at>=v_start and event.recognized_at<v_end
    and not exists (select 1 from public.settlement_items item join public.settlement_statements prior on prior.id=item.statement_id where prior.partner_id=p_partner and prior.status in ('CONFIRMED','PAID') and item.ref_id=event.ref_id and item.ref_type=event.ref_type)
    and not (event.ref_type in ('REFUND','WORKSHOP_REFUND') and exists (select 1 from public.partner_recoveries recovery where recovery.partner_id=p_partner and recovery.refund_id=event.ref_id))), items as (
      select event.ref_type,event.ref_id,sum(event.gross+event.refund) amount,case when sum(event.refund)>0 then 'DEBIT' else 'CREDIT' end direction,min(event.recognized_at) recognized_at,sum(event.fee) recognized_fee from period_events event group by event.ref_type,event.ref_id
      union all select 'REFUND_COMMISSION',event.ref_id,-sum(event.fee),'CREDIT',min(event.recognized_at),null from period_events event where event.refund>0 group by event.ref_id having sum(event.fee)<0
      union all select 'SUB_ORDER_SHIPPING',event.ref_id,sum(event.shipping+event.shipping_refund),'DEBIT',min(event.recognized_at),null from period_events event where event.ref_type='SUB_ORDER' group by event.ref_id
      union all select 'REFUND_SHIPPING',event.ref_id,sum(event.shipping_refund),'DEBIT',min(event.recognized_at),null from period_events event where event.ref_type='REFUND' and event.shipping_refund>0 group by event.ref_id
    ) insert into public.settlement_items(statement_id,ref_type,ref_id,amount,direction,recognized_at,recognized_fee) select v_statement.id,ref_type,ref_id,amount,direction,recognized_at,recognized_fee from items;
  select coalesce(sum(event.gross),0),coalesce(sum(event.refund),0),coalesce(sum(event.shipping),0),coalesce(sum(event.shipping_refund),0),coalesce(sum(event.fee),0)
    into v_gross,v_refund,v_shipping,v_shipping_refund,v_fee
    from public.finance_recognition_events event
    where event.partner_id=p_partner and event.recognized_at>=v_start and event.recognized_at<v_end
      and not exists (select 1 from public.settlement_items prior_item join public.settlement_statements prior_statement on prior_statement.id=prior_item.statement_id
        where prior_statement.partner_id=p_partner and prior_statement.status in ('CONFIRMED','PAID') and prior_item.ref_id=event.ref_id and prior_item.ref_type=event.ref_type)
      and not (event.ref_type in ('REFUND','WORKSHOP_REFUND') and exists (select 1 from public.partner_recoveries recovery where recovery.partner_id=p_partner and recovery.refund_id=event.ref_id));
  insert into public.settlement_items(statement_id,ref_type,ref_id,amount,direction) select v_statement.id,'ADJUSTMENT',adjustment.id,abs(adjustment.amount),case when adjustment.amount<0 then 'DEBIT' else 'CREDIT' end from public.adjustments adjustment where adjustment.partner_id=p_partner and adjustment.created_at>=v_start and adjustment.created_at<v_end;
  select coalesce(sum(case when direction='DEBIT' then -amount else amount end),0) into v_adjustments from public.settlement_items where statement_id=v_statement.id and ref_type='ADJUSTMENT';
  v_net := v_gross-v_refund+v_shipping-v_shipping_refund-v_fee+v_adjustments;
  for v_recovery in select recovery.id,recovery.amount-recovery.recovered_amount-coalesce((select sum(item.amount) from public.settlement_items item join public.settlement_statements draft on draft.id=item.statement_id where item.ref_type='RECOVERY' and item.ref_id=recovery.id and draft.status='DRAFT'),0) remaining from public.partner_recoveries recovery where recovery.partner_id=p_partner and recovery.amount>recovery.recovered_amount order by recovery.created_at,recovery.id for update loop
    exit when v_net<=0; v_applied:=least(v_net,v_recovery.remaining); if v_applied>0 then insert into public.settlement_items(statement_id,ref_type,ref_id,amount,direction) values(v_statement.id,'RECOVERY',v_recovery.id,v_applied,'DEBIT'); v_recoveries:=v_recoveries+v_applied; v_net:=v_net-v_applied; end if;
  end loop;
  update public.settlement_statements set gross_amount=v_gross,refund_amount=v_refund,shipping_amount=v_shipping,shipping_refund_amount=v_shipping_refund,platform_fee=v_fee,adjustments=v_adjustments-v_recoveries-v_carried,net_payable=v_net where id=v_statement.id;
  return jsonb_build_object('statement_id',v_statement.id,'gross',v_gross,'refund',v_refund,'shipping',v_shipping,'shipping_refund',v_shipping_refund,'platform_fee',v_fee,'adjustments',v_adjustments,'recoveries',v_recoveries,'net',v_net);
end;
$$;
