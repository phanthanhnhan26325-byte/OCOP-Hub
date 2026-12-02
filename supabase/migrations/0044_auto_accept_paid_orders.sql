create or replace function public.apply_payment_success(
  p_payment_id uuid,
  p_provider text,
  p_provider_txn_id text,
  p_event_id text,
  p_amount numeric
) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  v_payment payments%rowtype;
  v_item record;
  v_child record;
begin
  begin
    insert into payment_events (payment_id, event_id, signature_valid, raw, processed)
    values (
      p_payment_id,
      p_event_id,
      true,
      jsonb_build_object('provider', p_provider, 'txn', p_provider_txn_id),
      false
    );
  exception when unique_violation then
    return jsonb_build_object('result', 'DUPLICATE_EVENT');
  end;

  select * into v_payment
  from public.payments
  where id = p_payment_id
  for update;

  if not found then
    raise exception 'PAYMENT_NOT_FOUND';
  end if;

  if v_payment.amount <> p_amount then
    raise exception 'AMOUNT_MISMATCH: expected %, got %', v_payment.amount, p_amount;
  end if;

  insert into payment_transactions (
    payment_id, type, provider, provider_txn_id, amount, status
  )
  values (
    p_payment_id, 'PAYMENT', p_provider, p_provider_txn_id, p_amount, 'SUCCESS'
  )
  on conflict (provider, provider_txn_id, type) do nothing;

  if v_payment.status = 'PAID' then
    update payment_events set processed = true where event_id = p_event_id;
    return jsonb_build_object('result', 'ALREADY_PAID');
  end if;

  if v_payment.status not in ('PENDING', 'CREATED', 'FAILED') then
    raise exception 'INVALID_PAYMENT_STATE:%', v_payment.status;
  end if;

  update payments
  set status = 'PAID',
      updated_at = now()
  where id = p_payment_id
    and status in ('CREATED', 'PENDING', 'FAILED');

  begin
    if v_payment.purpose = 'ORDER' then
      update orders
      set status = 'PAID',
          updated_at = now()
      where id = v_payment.reference_id
        and status in ('PAYMENT_PENDING', 'CREATED');

      if not found then
        raise exception 'ORDER_STATE_INVALID';
      end if;

      for v_child in
        update public.orders
        set status = 'ACCEPTED',
            updated_at = now()
        where parent_order_id = v_payment.reference_id
          and status = 'CREATED'
        returning id
      loop
        insert into public.order_status_history (
          order_id, from_status, to_status, actor_role, reason
        )
        values (
          v_child.id,
          'CREATED',
          'ACCEPTED',
          'SYSTEM',
          'Automatically accepted after verified payment via ' || p_provider
        );
      end loop;

      insert into order_status_history (
        order_id, from_status, to_status, actor_role, reason
      )
      select
        id, 'PAYMENT_PENDING', 'PAID', 'SYSTEM', 'webhook:' || p_provider
      from orders
      where id = v_payment.reference_id;

      for v_item in
        select oi.product_id, oi.qty
        from order_items oi
        join orders o on o.id = oi.order_id
        where o.parent_order_id = v_payment.reference_id
      loop
        update product_availability
        set available_qty = available_qty - v_item.qty,
            reserved_qty = greatest(reserved_qty - v_item.qty, 0),
            version = version + 1,
            updated_at = now()
        where product_id = v_item.product_id;

        insert into product_availability_history (
          product_id, change_type, qty_before, qty_after, ref_type, ref_id
        )
        values (
          v_item.product_id,
          'COMMIT',
          (
            select available_qty + v_item.qty
            from product_availability
            where product_id = v_item.product_id
          ),
          (
            select available_qty
            from product_availability
            where product_id = v_item.product_id
          ),
          'ORDER',
          v_payment.reference_id
        );
      end loop;

    elsif v_payment.purpose = 'WORKSHOP_REGISTRATION' then
      update workshop_registrations
      set status = 'CONFIRMED',
          hold_expires_at = null,
          updated_at = now()
      where id = v_payment.reference_id
        and status in ('PENDING', 'PAYMENT_PROCESSING');

      if not found then
        raise exception 'REGISTRATION_STATE_INVALID';
      end if;
    end if;

    update payments
    set business_sync_status = 'SYNCED',
        updated_at = now()
    where id = p_payment_id;

    update payment_events
    set processed = true
    where event_id = p_event_id;

  exception when others then
    update payments
    set business_sync_status = 'PENDING_SYNC',
        updated_at = now()
    where id = p_payment_id;

    insert into audit_logs (
      actor_role, action, entity_type, entity_id, after
    )
    values (
      'SYSTEM',
      'PAYMENT_BUSINESS_SYNC_FAILED',
      'payment',
      p_payment_id::text,
      jsonb_build_object('error', SQLERRM)
    );
  end;

  return jsonb_build_object('result', 'APPLIED', 'payment_id', p_payment_id);
end $$;

create or replace function public.sync_pending_payments()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v record;
  v_item record;
  v_child record;
  v_availability public.product_availability%rowtype;
  v_order_status public.order_status;
  v_rows integer;
  v_ok integer := 0;
  v_fail integer := 0;
begin
  for v in
    select id, purpose, reference_id
    from public.payments
    where status = 'PAID'
      and business_sync_status = 'PENDING_SYNC'
    for update skip locked
  loop
    begin
      if v.purpose = 'ORDER' then
        select status into v_order_status
        from public.orders
        where id = v.reference_id
        for update;
        if not found then
          raise exception 'ORDER_NOT_FOUND';
        end if;

        update public.orders
        set status = 'PAID',
            updated_at = now()
        where id = v.reference_id
          and status in ('PAYMENT_PENDING', 'CREATED');
        get diagnostics v_rows = row_count;

        if v_rows = 0 and v_order_status <> 'PAID' then
          raise exception 'ORDER_STATE_INVALID';
        end if;

        for v_child in
          select id, status
          from public.orders
          where parent_order_id = v.reference_id
            and status in ('CREATED', 'PENDING_ACCEPTANCE')
          for update
        loop
          update public.orders
          set status = 'ACCEPTED',
              updated_at = now()
          where id = v_child.id;

          insert into public.order_status_history (
            order_id, from_status, to_status, actor_role, reason
          )
          values (
            v_child.id,
            v_child.status,
            'ACCEPTED',
            'SYSTEM',
            'Automatically accepted after verified payment sync retry'
          );
        end loop;

        for v_item in
          select oi.product_id, sum(oi.qty)::integer as qty
          from public.order_items oi
          join public.orders o on o.id = oi.order_id
          where o.parent_order_id = v.reference_id
          group by oi.product_id
        loop
          select * into v_availability
          from public.product_availability
          where product_id = v_item.product_id
          for update;

          if not found
             or v_availability.available_qty < v_item.qty
             or v_availability.reserved_qty < v_item.qty then
            raise exception 'INVENTORY_RESERVATION_INVALID:%', v_item.product_id;
          end if;

          update public.product_availability
          set available_qty = available_qty - v_item.qty,
              reserved_qty = reserved_qty - v_item.qty,
              version = version + 1,
              updated_at = now()
          where product_id = v_item.product_id;

          insert into public.product_availability_history (
            product_id, change_type, qty_before, qty_after, ref_type, ref_id
          )
          values (
            v_item.product_id,
            'COMMIT',
            v_availability.available_qty,
            v_availability.available_qty - v_item.qty,
            'ORDER',
            v.reference_id
          );
        end loop;

        insert into public.order_status_history (
          order_id, from_status, to_status, actor_role, reason
        )
        select v.reference_id, v_order_status, 'PAID', 'SYSTEM', 'payment_sync_retry'
        where v_rows > 0;
      elsif v.purpose = 'WORKSHOP_REGISTRATION' then
        update public.workshop_registrations
        set status = 'CONFIRMED',
            hold_expires_at = null,
            updated_at = now()
        where id = v.reference_id
          and status in ('PENDING', 'PAYMENT_PROCESSING');
        get diagnostics v_rows = row_count;

        if v_rows = 0 and not exists (
          select 1
          from public.workshop_registrations
          where id = v.reference_id and status = 'CONFIRMED'
        ) then
          raise exception 'REGISTRATION_STATE_INVALID';
        end if;
      else
        raise exception 'UNSUPPORTED_PAYMENT_PURPOSE:%', v.purpose;
      end if;

      update public.payments
      set business_sync_status = 'SYNCED',
          updated_at = now()
      where id = v.id;
      v_ok := v_ok + 1;
    exception when others then
      v_fail := v_fail + 1;
      insert into public.audit_logs (
        actor_role, action, entity_type, entity_id, after
      )
      values (
        'SYSTEM',
        'PAYMENT_BUSINESS_SYNC_RETRY_FAILED',
        'payment',
        v.id::text,
        jsonb_build_object('error', SQLERRM)
      );
    end;
  end loop;

  return jsonb_build_object('synced', v_ok, 'failed', v_fail);
end;
$$;

with auto_accepted as (
  update public.orders as child
  set status = 'ACCEPTED',
      updated_at = now()
  from public.payments as payment
  where child.order_level = 'CHILD'
    and child.status = 'PENDING_ACCEPTANCE'
    and child.parent_order_id = payment.reference_id
    and payment.purpose = 'ORDER'
    and payment.status = 'PAID'
    and payment.business_sync_status = 'SYNCED'
  returning child.id
)
insert into public.order_status_history (
  order_id, from_status, to_status, actor_role, reason
)
select
  id,
  'PENDING_ACCEPTANCE',
  'ACCEPTED',
  'SYSTEM',
  'Automatically accepted after verified payment migration'
from auto_accepted;
