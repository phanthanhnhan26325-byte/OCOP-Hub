create or replace function public.partner_reject_order(
  p_partner uuid,
  p_order uuid,
  p_reason text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders%rowtype;
  v_payment public.payments%rowtype;
  v_request public.order_service_requests%rowtype;
  v_reason text := nullif(trim(coalesce(p_reason, '')), '');
  v_refund_status text := 'NOT_REQUIRED';
  v_pending_refunds numeric := 0;
  v_parent_order_id uuid;
  v_payment_found boolean := false;
begin
  if not exists (
    select 1
    from public.user_roles ur
    join public.partner_profiles pp on pp.user_id = ur.user_id
    where ur.user_id = p_partner
      and ur.role = 'PARTNER'
      and pp.selling_status = 'APPROVED'
  ) then
    raise exception 'FORBIDDEN';
  end if;

  if length(coalesce(v_reason, '')) < 3 then
    raise exception 'VALIDATION: cần nhập lý do từ chối ít nhất 3 ký tự';
  end if;

  select * into v_order
  from public.orders
  where id = p_order
    and partner_id = p_partner
    and order_level = 'CHILD';
  if not found then
    raise exception 'ORDER_NOT_FOUND';
  end if;
  v_parent_order_id := v_order.parent_order_id;

  select * into v_payment
  from public.payments
  where purpose = 'ORDER'
    and reference_id = v_parent_order_id
  order by case
    when status in ('PAID', 'PARTIALLY_REFUNDED') then 0
    when status in ('CREATED', 'PENDING') then 1
    when status = 'REFUNDED' then 2
    else 3
  end, created_at desc
  limit 1
  for update;
  v_payment_found := found;

  select * into v_order
  from public.orders
  where id = p_order
    and partner_id = p_partner
    and order_level = 'CHILD'
  for update;
  if not found or v_order.parent_order_id is distinct from v_parent_order_id then
    raise exception 'ORDER_NOT_FOUND';
  end if;

  if v_order.status not in ('PENDING_ACCEPTANCE', 'ACCEPTED') then
    raise exception 'ORDER_STATE_INVALID: chỉ có thể từ chối đơn đang chờ tiếp nhận hoặc đã tiếp nhận';
  end if;

  if exists (
    select 1
    from public.order_service_requests
    where order_id = v_order.id
      and status in ('REQUESTED', 'APPROVED', 'RETURN_SENT')
  ) then
    raise exception 'ORDER_STATE_INVALID: đơn đang có yêu cầu xử lý khác';
  end if;

  if v_payment_found then
    if v_payment.status in ('PAID', 'PARTIALLY_REFUNDED') then
      v_refund_status := 'PENDING';
      if v_payment.amount - v_payment.refunded_amount < v_order.total then
        raise exception 'AMOUNT_EXCEEDS: số dư thanh toán còn lại không đủ để hoàn phần đơn';
      end if;
    elsif v_payment.status in ('CREATED', 'PENDING') then
      v_refund_status := 'RESERVED';
    elsif v_payment.status = 'REFUNDED' then
      raise exception 'AMOUNT_EXCEEDS: khoản thanh toán đã được hoàn toàn bộ';
    end if;

    select coalesce(sum(refund_amount), 0) into v_pending_refunds
    from public.order_service_requests
    where payment_id = v_payment.id
      and refund_status in ('PENDING', 'RESERVED');
    if v_refund_status in ('PENDING', 'RESERVED')
       and v_payment.amount - v_payment.refunded_amount - v_pending_refunds < v_order.total then
      raise exception 'AMOUNT_EXCEEDS: các yêu cầu hoàn tiền đang chờ vượt quá số tiền đã thanh toán';
    end if;
  end if;

  insert into public.order_service_requests (
    order_id, customer_id, partner_id, request_type, status, reason,
    payment_id, refund_amount, refund_status
  )
  values (
    v_order.id, v_order.customer_id, p_partner, 'CANCELLATION', 'CANCELLED',
    v_reason,
    case when v_refund_status in ('PENDING', 'RESERVED') then v_payment.id else null end,
    case when v_refund_status in ('PENDING', 'RESERVED') then v_order.total else 0 end,
    v_refund_status
  )
  returning * into v_request;

  update public.orders
  set status = 'REJECTED_BY_PARTNER',
      updated_at = now()
  where id = v_order.id;

  insert into public.order_status_history (
    order_id, from_status, to_status, actor_id, actor_role, reason
  )
  values (
    v_order.id, v_order.status, 'REJECTED_BY_PARTNER', p_partner, 'PARTNER', v_reason
  );

  return jsonb_build_object(
    'ok', true,
    'status', 'REJECTED_BY_PARTNER',
    'requestId', v_request.id,
    'refundStatus', v_refund_status
  );
end;
$$;

revoke all on function public.partner_reject_order(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.partner_reject_order(uuid, uuid, text) to service_role;
